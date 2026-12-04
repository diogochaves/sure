# The user's own "I've seen this" on a transaction, separate from manual
# reconciliation (reconciled_status: does it match the statement). Rows the
# user types in are born reviewed; rows from a provider or an import arrive
# unreviewed, even when rules or AI categorized them, because a category set
# automatically is only a suggestion.
#
# Card installments of one purchase are reviewed together: reviewing one marks
# its siblings, and an installment that arrives after a sibling was reviewed is
# born reviewed. Siblings are found as UpcomingInstallments groups a purchase:
# same account, same name without the "N/M" suffix, same amount, same count.
module Entry::Reviewable
  extend ActiveSupport::Concern

  INSTALLMENT_SUFFIX = /\s*(\d+)\s*\/\s*(\d+)\s*\z/

  included do
    scope :reviewed, -> { where.not(reviewed_at: nil) }
    scope :unreviewed, -> { where(reviewed_at: nil) }

    # What the review queue lists: unreviewed transactions that have happened.
    # Future-dated rows (scheduled installments) join it when their date comes,
    # unless their purchase was reviewed first.
    scope :awaiting_review, -> {
      where(entryable_type: "Transaction", reviewed_at: nil, excluded: false)
        .where("entries.date <= ?", Date.current)
        .merge(Entry.excluding_split_parents)
    }

    # The part of the queue still without a category, which "Categorize with
    # AI" sends out: kinds that never carry a category are left alone.
    scope :awaiting_review_uncategorized, -> {
      awaiting_review.joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
                     .where(transactions: { category_id: nil })
                     .where.not(transactions: { kind: Transaction::UNCATEGORIZED_EXCLUDED_KINDS })
    }

    # Of those, the ones the AI hasn't looked at yet, and the ones it left blank.
    scope :awaiting_review_ai_untried, -> { awaiting_review_uncategorized.where(transactions: { ai_category_declined_at: nil }) }
    scope :awaiting_review_ai_declined, -> { awaiting_review_uncategorized.where.not(transactions: { ai_category_declined_at: nil }) }

    before_create :inherit_review_from_installments, if: -> { reviewed_at.nil? && transaction? }
  end

  class_methods do
    # How many items the review queue holds, as the transactions list shows
    # them: a transfer whose two legs both await review is one row there, and
    # reviewing either leg reviews both.
    def awaiting_review_count
      queue = awaiting_review
      transaction_ids = queue.select(:entryable_id)
      queue.count - Transfer.where(inflow_transaction_id: transaction_ids, outflow_transaction_id: transaction_ids).count
    end

    # Marks the entries, their installment siblings and their transfers' other
    # legs as reviewed. Returns the ids that changed. Both writes move
    # updated_at, which Family#entries_cache_version reads, so results cached
    # under a review filter (the transactions summary's totals) are redone.
    def mark_reviewed!(entry_ids, at: Time.current)
      ids = with_review_companions(entry_ids)
      changed = Entry.unreviewed.where(id: ids).pluck(:id)
      Entry.where(id: changed).update_all(reviewed_at: at, updated_at: Time.current) if changed.any?
      changed
    end

    # Puts the entries (and their companions) back in the queue.
    def mark_unreviewed!(entry_ids)
      ids = with_review_companions(entry_ids)
      changed = Entry.reviewed.where(id: ids).pluck(:id)
      Entry.where(id: changed).update_all(reviewed_at: nil, updated_at: Time.current) if changed.any?
      changed
    end

    def with_review_companions(entry_ids)
      entries = Entry.where(id: entry_ids, entryable_type: "Transaction").to_a
      return [] if entries.empty?

      ids = entries.map(&:id)
      ids += entries.flat_map { |e| e.installment_siblings.pluck(:id) }
      ids += transfer_counterpart_ids(entries.map(&:entryable_id))
      ids.uniq
    end

    private
      def transfer_counterpart_ids(transaction_ids)
        transfers = Transfer.where(inflow_transaction_id: transaction_ids)
                            .or(Transfer.where(outflow_transaction_id: transaction_ids))
        other_ids = transfers.pluck(:inflow_transaction_id, :outflow_transaction_id).flatten - transaction_ids
        return [] if other_ids.empty?

        Entry.where(entryable_type: "Transaction", entryable_id: other_ids).pluck(:id)
      end
  end

  def reviewed?
    reviewed_at.present?
  end

  def awaiting_review?
    transaction? && !reviewed? && !excluded? && !scheduled? && !split_parent?
  end

  def mark_reviewed!
    self.class.mark_reviewed!([ id ])
    refresh_reviewed_at
  end

  def mark_unreviewed!
    self.class.mark_unreviewed!([ id ])
    refresh_reviewed_at
  end

  # The other installments of this entry's purchase, or none when its name has
  # no "N/M" suffix.
  def installment_siblings
    match = name.to_s.match(INSTALLMENT_SUFFIX)
    return Entry.none unless match && match[2].to_i > 1

    base = name.sub(INSTALLMENT_SUFFIX, "")
    Entry.where(account_id: account_id, entryable_type: "Transaction", amount: amount)
         .where.not(id: id)
         .where("entries.name ~ ?", "^#{Regexp.escape(base)}\\s*\\d+\\s*/\\s*#{match[2].to_i}\\s*$")
  end

  private
    # Reads the stored value without a reload, which would drop the record's
    # saved_changes that callers still look at after an update.
    def refresh_reviewed_at
      self[:reviewed_at] = Entry.where(id: id).pick(:reviewed_at)
      clear_attribute_changes([ :reviewed_at ])
      self
    end

    def inherit_review_from_installments
      self.reviewed_at = Time.current if installment_siblings.reviewed.exists?
    end
end
