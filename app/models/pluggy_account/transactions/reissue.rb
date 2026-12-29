# frozen_string_literal: true

# Points entries at the new ids Pluggy gave their transactions.
#
# Pluggy gives every transaction a new id when a bank is connected again, and
# now and then one whose date, amount or description the bank changed. Entries
# are found by id, so without this the new row would be booked beside the old
# entry, and whatever the user did to that one would stay behind.
#
# An entry that is gone from Pluggy and a new row are the same transaction when
# they carry the bank's own id for it or, failing that, agree on day, amount,
# currency and name, and there are as many of one as of the other. Installments
# of one purchase can agree on all of that, so their numbers have to match too.
# Anything else is left alone.
class PluggyAccount::Transactions::Reissue
  Row = Data.define(:id, :provider_id, :installment, :date, :amount, :currency, :name) do
    def bank_key = ([ provider_id, installment ] if provider_id)
    def likeness = [ date.iso8601, amount, currency, name, installment ]
  end

  # @param rows [Array<Row>] the rows about to be booked
  # @param listed_ids [Array<String>] every id in the snapshot
  def initialize(pluggy_account, rows:, listed_ids:)
    @pluggy_account = pluggy_account
    @rows = rows
    @listed_ids = listed_ids
  end

  # @return [Integer] how many entries follow a new id
  def call
    @new_rows = rows.reject { |row| booked_ids.include?(row.id) }
    return 0 if new_rows.empty?

    moved = pair_by(new_rows, candidates, row_key: :bank_key.to_proc, entry_key: method(:entry_bank_key))
    moved += pair_by(new_rows - moved.map(&:first), candidates - moved.map(&:last), row_key: :likeness.to_proc, entry_key: method(:entry_likeness))

    moved.each { |row, entry| entry.update!(external_id: row.id) }
    log(moved.size) if moved.any?
    moved.size
  end

  private

    attr_reader :pluggy_account, :rows, :listed_ids, :new_rows

    def entries
      pluggy_account.current_account.entries.where(source: "pluggy", entryable_type: "Transaction")
    end

    def booked_ids
      @booked_ids ||= entries.where(external_id: rows.map(&:id)).pluck(:external_id).to_set
    end

    # The entries that are gone and could be one of the new rows.
    def candidates
      @candidates ||= entries.where.not(external_id: listed_ids)
        .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
        .where("transactions.extra -> 'pluggy' ->> 'provider_id' IN (:ids) OR transactions.extra -> 'pluggy' ->> 'date' IN (:days)",
               ids: new_rows.filter_map(&:provider_id), days: new_rows.map { |row| row.date.iso8601 }.uniq)
        .includes(:entryable).order(:date, :id).select { |entry| gone?(entry) }
    end

    # Pairs what shares a key, when both sides have as many: which of two
    # identical purchases gets which id makes no difference.
    def pair_by(some_rows, some_entries, row_key:, entry_key:)
      entries_by_key = some_entries.group_by(&entry_key)
      some_rows.group_by(&row_key).flat_map do |key, alike|
        matches = entries_by_key[key]
        key && matches&.size == alike.size ? alike.zip(matches) : []
      end
    end

    # Whether not being listed proves an entry's transaction is gone. It does
    # inside the days this read covered, and for any that came from an earlier
    # connection to the bank.
    def gone?(entry)
      stored(entry)["account_id"] != pluggy_account.account_id || stored(entry)["date"].to_s > pluggy_account.transactions_window_start.to_s
    end

    def entry_bank_key(entry)
      [ stored(entry)["provider_id"], stored(entry)["installment"] ] if stored(entry)["provider_id"]
    end

    # The name Pluggy gave it, since the user can have changed the entry's.
    def entry_likeness(entry)
      [ stored(entry)["date"], entry.amount, entry.currency, stored(entry)["name"] || entry.name, stored(entry)["installment"] ]
    end

    def stored(entry)
      entry.entryable.extra.to_h["pluggy"].to_h
    end

    def log(count)
      DebugLogEntry.capture(
        category: "provider_sync", level: "info", message: "Pluggy gave transactions new ids; their entries follow", source: self.class.name,
        provider_key: "pluggy", family: pluggy_account.pluggy_item.family, account_provider: pluggy_account.account_provider,
        metadata: { pluggy_account_id: pluggy_account.id, count: count }
      )
    end
end
