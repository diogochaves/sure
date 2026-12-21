# The categories the user chose by hand since a point in time: what "learn
# from my corrections" turns into rules and household notes, in the Sure (the
# AI) and in the terminal review alike.
#
# A hand choice is a category lock (the web locks category_id when the user
# sets it) with no automatic claim behind the category now in place. When an
# automatic claim (rule, AI, Bayes, similar, agent) had set a different one,
# the row is a correction and keeps what was suggested; otherwise the user
# filled a blank.
class Transaction::CategoryCorrections
  Correction = Data.define(:transaction, :category, :suggested_source, :suggested_category, :suggested_rule) do
    def corrected? = suggested_source.present?
  end

  def initialize(family, since:, limit: 200)
    @family = family
    @since = since
    @limit = limit
  end

  def to_a
    @to_a ||= begin
      transactions = candidates.to_a
      origins = Transaction::CategoryOrigin.for_transactions(transactions)
      hand_set = transactions.reject { |t| origins.key?(t.id) }
      suggestions = latest_other_claims(hand_set)
      hand_set.map do |t|
        source, value, metadata = suggestions[t.id]
        Correction.new(
          transaction: t,
          category: t.category,
          suggested_source: source,
          suggested_category: value && categories[value.to_s],
          suggested_rule: metadata&.dig("rule_id") && rule_names[metadata["rule_id"]]
        )
      end
    end
  end

  def any? = to_a.any?

  private
    attr_reader :family, :since, :limit

    def candidates
      scope = Transaction.joins(:entry)
                         .where(entries: { account_id: family.accounts.select(:id), parent_entry_id: nil })
                         .where.not(category_id: nil)
                         .where("transactions.locked_attributes ? 'category_id'")
                         .includes(:category, :entry)
                         .order(Arel.sql("(transactions.locked_attributes->>'category_id')::timestamptz DESC"))
                         .limit(limit)
      return scope unless since

      scope.where("(transactions.locked_attributes->>'category_id')::timestamptz > ?", since)
    end

    # The newest automatic claim on each row whose value differs from what the
    # user chose: what they corrected. Superseded claims count, since the
    # correction is what superseded them.
    def latest_other_claims(transactions)
      return {} if transactions.empty?

      by_id = transactions.index_by(&:id)
      rows = DataEnrichment.where(enrichable_type: "Transaction", enrichable_id: by_id.keys,
                                  attribute_name: "category_id", source: Transaction::CategoryOrigin::SOURCES)
                           .order(updated_at: :desc)
                           .pluck(:enrichable_id, :source, :value, :metadata)
      rows.each_with_object({}) do |(id, source, value, metadata), found|
        next if found.key?(id) || value.to_s == by_id[id].category_id.to_s

        found[id] = [ source, value, metadata ]
      end
    end

    def categories
      @categories ||= family.categories.pluck(:id, :name).to_h.transform_keys(&:to_s)
    end

    def rule_names
      @rule_names ||= family.rules.pluck(:id, :name).to_h
    end
end
