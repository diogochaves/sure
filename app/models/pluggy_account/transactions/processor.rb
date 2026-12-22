# frozen_string_literal: true

# Books the rows of an account's snapshot as entries of the account it is
# linked to. Account::ProviderImportAdapter finds the entry a row already has,
# by its Pluggy id, and keeps what the user edited.
class PluggyAccount::Transactions::Processor
  include PluggyAccount::DataHelpers

  def initialize(pluggy_account)
    @pluggy_account = pluggy_account
  end

  # A row without an id, an amount or a date can never be booked, so it is
  # skipped instead of failing the account on every sync. A row that raises
  # does fail it, and is tried again on the next one.
  def process
    imported = 0
    skipped_ids = []
    errors = []

    rows.each do |row|
      import_row(row) ? imported += 1 : skipped_ids << row[:id]
    rescue => e
      Rails.logger.error("Pluggy transaction #{row[:id]} could not be booked: #{e.class}: #{e.message}")
      errors << { transaction_id: row[:id], error: "#{e.class}: #{e.message}" }
    end

    { success: errors.empty?, total: rows.size, imported: imported, skipped_ids: skipped_ids, errors: errors }
  end

  private

    attr_reader :pluggy_account

    def account
      pluggy_account.current_account
    end

    def import_adapter
      @import_adapter ||= Account::ProviderImportAdapter.new(account)
    end

    # The rows this import books.
    def rows
      @rows ||= snapshot.reject { |row| pending?(row) && !include_pending? }
    end

    def snapshot
      @snapshot ||= Array(pluggy_account.raw_transactions_payload).map(&:with_indifferent_access)
    end

    # @return [Entry, nil] nil when the row cannot be booked
    def import_row(row)
      booking = booking(row)
      return if row[:id].blank? || booking.nil?

      import_adapter.import_transaction(
        external_id: row[:id].to_s,
        source: "pluggy",
        name: transaction_name(row).first(255),
        extra: { "pluggy" => metadata(row) },
        # Pluggy normally keeps a transaction's id from pending to posted, so
        # a pending entry of the same amount is likely another purchase.
        allow_pending_matching: false,
        name_extra_keys: { "pluggy" => [ "merchant" ] },
        # A field Pluggy stops sending goes away instead of staying from an
        # older sync.
        replace_extra_namespaces: [ "pluggy" ],
        **booking
      )
    end

    # What a row is booked with, or nil without an amount or a date.
    def booking(row)
      amount = signed_amount(row)
      date = parse_date(row[:date])
      return if amount.nil? || date.nil?

      currency = row[:currencyCode].presence || account.currency
      { amount: round_money(amount, currency), currency: currency, date: date }
    end

    # In Sure, money out is positive. Pluggy signs a bank account from its
    # holder's side, where money out is negative, and a card from its bill's
    # side, where a purchase is positive (docs.pluggy.ai/docs/transactions).
    def signed_amount(row)
      amount = parse_decimal(row[:amount])
      amount && (credit_card? ? amount : -amount)
    end

    def credit_card?
      pluggy_account.account_type == "CREDIT"
    end

    # The merchant joined to the bank's description when both come and differ:
    # the merchant alone would give different transactions the same name.
    def transaction_name(row)
      merchant = merchant_name(row).presence
      description = row[:description].presence
      return "#{merchant} - #{description}" if merchant && description && !merchant.strip.casecmp?(description.strip)

      description || merchant || I18n.t("pluggy_items.transaction_default_name")
    end

    def merchant_name(row)
      row[:merchant].is_a?(Hash) ? row[:merchant][:name] : row[:merchant]
    end

    def metadata(row)
      {
        "id" => row[:id],
        "pending" => pending?(row),
        "merchant" => merchant_name(row),
        "category" => row[:category],
        "category_id" => row[:categoryId]
      }.compact
    end

    def pending?(row)
      row[:status] == "PENDING"
    end

    # PLUGGY_INCLUDE_PENDING when set, else the instance's own setting.
    def include_pending?
      override = Rails.configuration.x.pluggy.include_pending
      override.nil? ? Setting.syncs_include_pending : override
    end
end
