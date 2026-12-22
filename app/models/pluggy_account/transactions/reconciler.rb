# frozen_string_literal: true

# Removes the entries of transactions Pluggy stopped reporting. An authorization
# that never posts goes away, and so does a row that came back under a new id
# Reissue could not follow: left in place, the old entry would count twice, or
# for nothing.
#
# Runs only after every row of a snapshot was booked. An entry goes when
# Pluggy dates it inside the days the read covered and the snapshot does not
# list it, unless the user worked on it: that one is kept, and logged for them
# to decide.
#
# One run removes a few entries at most, so an answer that wrongly leaves rows
# out costs little. The rest goes on the next syncs.
class PluggyAccount::Transactions::Reconciler
  include PluggyAccount::DataHelpers

  REMOVAL_LIMIT = 5
  # Of the account's Pluggy entries, when that is more than REMOVAL_LIMIT.
  REMOVAL_SHARE = 0.1

  def initialize(pluggy_account)
    @pluggy_account = pluggy_account
  end

  # @return [Integer] how many entries were removed
  def reconcile
    removed = 0
    gone = unreported_entries
    limit = [ REMOVAL_LIMIT, (entries.count * REMOVAL_SHARE).floor ].max

    gone.each_with_index do |entry, index|
      if removed == limit
        log("warn", "Pluggy stopped reporting more transactions than one sync may remove; #{gone.size - index} are left for the next ones", limit: limit)
        break
      end
      removed += 1 if remove(entry)
    end
    removed
  end

  # The days compared are Pluggy's, since an installment can be booked months
  # after its own (Installments). An entry without one proves nothing, and nor
  # does an empty snapshot. The first day is left out: Pluggy counts days in
  # UTC, so the read may have started partway through it.
  def unreported_entries
    rows = Array(pluggy_account.raw_transactions_payload)
    first_day = pluggy_account.transactions_window_start
    return [] if rows.empty? || first_day.nil?

    # The entry's own date only narrows the search.
    entries.where("entries.date > ?", first_day).where.not(external_id: rows.map { |row| row["id"].to_s })
           .includes(:entryable).order(:date, :id)
           .select { |entry| (day = parse_date(entry.entryable.extra.to_h.dig("pluggy", "date"))) && day > first_day }
  end

  private

    attr_reader :pluggy_account

    # A category or merchant that was set and locked by a categorizer is not
    # the user's work. Confirming a transfer locks the kind, and is checked on
    # its own.
    AUTOMATIC_LOCKS = { "category_id" => Transaction::AUTO_CATEGORY_SOURCES, "merchant_id" => %w[ai similar] }.freeze

    def entries
      pluggy_account.current_account.entries.where(source: "pluggy", entryable_type: "Transaction")
    end

    # Locked and read again before the check, so an edit saved meanwhile is
    # seen. The order (transfer, transaction, entry) is the one confirming a
    # transfer and splitting an entry take, so none waits for the other.
    # @return [Boolean] whether it was removed
    def remove(entry)
      kept = Entry.transaction do
        Transfer.where(inflow_transaction_id: entry.entryable_id).or(Transfer.where(outflow_transaction_id: entry.entryable_id)).order(:id).lock.load
        entry.entryable.lock!
        entry.lock!
        worked_on?(entry) || !entry.destroy!
      end

      kept ? log_kept(entry) : log("info", "Pluggy stopped reporting a transaction; removed", **identity(entry), date: entry.date)
      !kept
    end

    # An entry that is kept stays in the days every sync reads for weeks. It is
    # logged the first time.
    def log_kept(entry)
      message = "Pluggy stopped reporting a transaction; kept, since it was edited, excluded or reconciled"
      return if DebugLogEntry.where(source: self.class.name, message: message).where("metadata @> ?", identity(entry).to_json).exists?

      log("warn", message, **identity(entry), date: entry.date)
    end

    def identity(entry)
      { entry_id: entry.id, external_id: entry.external_id }
    end

    def worked_on?(entry)
      transaction = entry.entryable

      entry.protected_from_sync? || entry.statement_reconciled? || !entry.unreconciled? || entry.notes.present? || entry.locked_attributes.present? ||
        entry.parent_entry_id.present? || entry.child_entries.exists? ||
        transaction.taggings.exists? || transaction.attachments.attached? ||
        # A match Sure only suggested is not the user's.
        [ transaction.transfer_as_inflow, transaction.transfer_as_outflow ].compact.any?(&:confirmed?) ||
        transaction.locked_attributes.keys.without("kind").any? { |attribute| locked_by_user?(transaction, attribute) }
    end

    def locked_by_user?(transaction, attribute)
      sources = AUTOMATIC_LOCKS[attribute]
      sources.nil? || Transaction.where(id: transaction.id).where(Transaction.enriched_from_sql(attribute, *sources)).none?
    end

    def log(level, message, **metadata)
      DebugLogEntry.capture(
        category: "provider_sync", level: level, message: message, source: self.class.name, provider_key: "pluggy",
        family: pluggy_account.pluggy_item.family, account_provider: pluggy_account.account_provider,
        metadata: { pluggy_account_id: pluggy_account.id, **metadata }
      )
    end
end
