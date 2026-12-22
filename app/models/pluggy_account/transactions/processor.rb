# frozen_string_literal: true

# Books the rows of an account's snapshot as entries of the account it is
# linked to. Account::ProviderImportAdapter finds the entry a row already has,
# by its Pluggy id, and keeps what the user edited.
class PluggyAccount::Transactions::Processor
  include PluggyAccount::DataHelpers

  # Pluggy's categories have 8 digits, the first two their group (GET
  # /categories). Money moved between the holder's own accounts (04) or in and
  # out of investments (03) is neither spending nor income. The exceptions are
  # a cash withdrawal (0401), which is spent where Sure cannot follow it, and
  # interest and dividends (0306), which are income.
  FUNDS_MOVEMENT_CATEGORY = /\A(?:04(?!01)|03(?!06))\d{6}\z/

  # A card authorization posts within days. One still pending after this long
  # is a leftover: banks keep the whole amount of a purchase in installments
  # pending next to the installments that posted.
  STALE_AUTHORIZATION_AGE = 30.days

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

    { success: errors.empty?, total: rows.size, imported: imported, skipped_ids: skipped_ids, errors: errors,
      sign_mismatch_ids: rows.select { |row| sign_mismatch?(row) }.pluck(:id) }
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
      @rows ||= snapshot.reject { |row| pending?(row) && (!include_pending? || stale_authorization?(row)) }
    end

    def stale_authorization?(row)
      date = parse_date(row[:date])
      credit_card? && date.present? && date < STALE_AUTHORIZATION_AGE.ago.to_date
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
        # A hint: a confirmed transfer or an entry the user edited wins over it.
        kind: ("funds_movement" if row[:categoryId].to_s.match?(FUNDS_MOVEMENT_CATEGORY)),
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
      amount, currency = charged_amount(row)
      date = parse_date(row[:date])
      return if amount.nil? || date.nil?

      date = installments.booking_date(row, date) if credit_card?
      { amount: round_money(amount, currency), currency: currency, date: date }
    end

    def installments
      @installments ||= PluggyAccount::Transactions::Installments.new(snapshot)
    end

    # A purchase in another currency is booked at what the account was charged
    # for it, when Pluggy says; else in the purchase's own currency.
    def charged_amount(row)
      return [ signed(row[:amountInAccountCurrency]), account.currency ] if converted?(row)

      [ signed(row[:amount]), row[:currencyCode].presence || account.currency ]
    end

    def converted?(row)
      row[:currencyCode].present? && row[:currencyCode] != account.currency && parse_decimal(row[:amountInAccountCurrency]).present?
    end

    # In Sure, money out is positive. Pluggy signs a bank account from its
    # holder's side, where money out is negative, and a card from its bill's
    # side, where a purchase is positive (docs.pluggy.ai/docs/transactions).
    def signed(value)
      amount = parse_decimal(value)
      amount && (credit_card? ? amount : -amount)
    end

    # Whether Pluggy's DEBIT or CREDIT disagrees with the amount's sign, which
    # is what the row is booked by. Reported, in case a bank signs its rows
    # the other way.
    def sign_mismatch?(row)
      amount = signed(row[:amount])
      return false if amount.nil? || amount.zero?

      row[:type] == (amount.positive? ? "CREDIT" : "DEBIT")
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
        # The day Pluggy dates it on, which Reconciler compares.
        "date" => parse_date(row[:date])&.iso8601,
        "pending" => pending?(row),
        "merchant" => merchant_name(row),
        "category" => row[:category],
        "category_id" => row[:categoryId],
        **original_amount(row)
      }.compact
    end

    # What a converted purchase cost in its own currency.
    def original_amount(row)
      return {} unless converted?(row)

      { "fx_from" => row[:currencyCode], "fx_amount" => parse_decimal(row[:amount])&.then { |amount| round_money(amount, row[:currencyCode]).to_s } }
    end

    # Pluggy keeps a card's purchases pending until their bill closes. One
    # already on a bill is spending like any other, so only an authorization
    # without a bill counts as pending.
    def pending?(row)
      row[:status] == "PENDING" && !(credit_card? && row.dig(:creditCardMetadata, :billPostDate).present?)
    end

    # PLUGGY_INCLUDE_PENDING when set, else the instance's own setting.
    def include_pending?
      override = Rails.configuration.x.pluggy.include_pending
      override.nil? ? Setting.syncs_include_pending : override
    end
end
