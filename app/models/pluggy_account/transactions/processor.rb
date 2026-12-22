# frozen_string_literal: true

# Books the rows of an account's snapshot as entries of the account it is
# linked to. Account::ProviderImportAdapter finds the entry a row already has,
# by its Pluggy id, and keeps what the user edited.
class PluggyAccount::Transactions::Processor
  include PluggyAccount::DataHelpers, CurrencyNormalizable

  # Pluggy's categories have 8 digits, the first two their group (GET
  # /categories). Money moved between the holder's own accounts (04) or in and
  # out of investments (03) is neither spending nor income. The exceptions are
  # a cash withdrawal (0401), which is spent where Sure cannot follow it, and
  # interest and dividends (0306), which are income.
  FUNDS_MOVEMENT_CATEGORY = /\A(?:04(?!01)|03(?!06))\d{6}\z/

  # A card purchase can stay pending until its bill is due, up to a month and
  # ten days or so. One still pending after this long is a leftover: banks keep
  # the whole amount of a purchase in installments pending next to the
  # installments that posted.
  STALE_AUTHORIZATION_AGE = 45.days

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
    follow_reissued_ids

    rows.each do |row|
      import_row(row) ? imported += 1 : skipped_ids << row[:id]
    rescue => e
      Rails.logger.error("Pluggy transaction #{row[:id]} could not be booked: #{e.class}: #{e.message}")
      errors << { transaction_id: row[:id], error: "#{e.class}: #{e.message}" }
    end

    { success: errors.empty?, total: rows.size, imported: imported, skipped_ids: skipped_ids, errors: errors,
      unknown_currency_ids: rows.select { |row| row[:currencyCode].present? && currency_of(row).nil? }.pluck(:id),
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
      pluggy_account.credit_card? && date.present? && date < STALE_AUTHORIZATION_AGE.ago.to_date
    end

    def snapshot
      @snapshot ||= Array(pluggy_account.raw_transactions_payload).map(&:with_indifferent_access)
    end

    def follow_reissued_ids
      reissued = rows.filter_map do |row|
        next if row[:id].blank? || (booking = booking(row)).nil?

        PluggyAccount::Transactions::Reissue::Row.new(
          id: row[:id].to_s, provider_id: row[:providerId].presence, installment: card_facts(row)["installment"], name: transaction_name(row).first(255),
          date: parse_date(row[:date]), amount: booking[:amount], currency: booking[:currency]
        )
      end
      PluggyAccount::Transactions::Reissue.new(pluggy_account, rows: reissued, listed_ids: snapshot.map { |row| row[:id].to_s }).call
    end

    # @return [Entry, nil] nil when the row cannot be booked
    def import_row(row)
      booking = booking(row)
      return if row[:id].blank? || booking.nil?

      entry = import_adapter.import_transaction(
        external_id: row[:id].to_s,
        source: "pluggy",
        name: transaction_name(row).first(255),
        extra: { "pluggy" => metadata(row) },
        # A hint: a confirmed transfer or an entry the user edited wins over it.
        kind: kind_for(row),
        # Pluggy normally keeps a transaction's id from pending to posted, so
        # a pending entry of the same amount is likely another purchase.
        allow_pending_matching: false,
        name_extra_keys: { "pluggy" => [ "merchant" ] },
        # A field Pluggy stops sending goes away instead of staying from an
        # older sync.
        replace_extra_namespaces: [ "pluggy" ],
        **booking
      )
      identify(entry, row)
    end

    # The adapter only links an entry the user typed or imported from a file,
    # and leaves its extra alone. It still has to be known by its transaction,
    # though not as pending.
    def identify(entry, row)
      transaction = entry.transaction
      transaction.update!(extra: transaction.extra.to_h.merge("pluggy" => metadata(row).except("pending"))) unless transaction.extra.to_h.key?("pluggy")
      entry
    end

    # "standard" only takes back a movement: one Pluggy has moved to another
    # category since would stay out of budgets for good.
    def kind_for(row)
      return "funds_movement" if row[:categoryId].to_s.match?(FUNDS_MOVEMENT_CATEGORY)

      "standard" if booked_as_movement.include?(row[:id].to_s)
    end

    # The ids of the rows booked before as movements, from Pluggy's category.
    def booked_as_movement
      @booked_as_movement ||= Transaction.joins(:entry).merge(account.entries.where(source: "pluggy", external_id: snapshot.pluck(:id)))
                                         .where(kind: "funds_movement").pluck("entries.external_id", Arel.sql("transactions.extra -> 'pluggy' ->> 'category_id'"))
                                         .filter_map { |id, category| id if category.to_s.match?(FUNDS_MOVEMENT_CATEGORY) }.to_set
    end

    # What a row is booked with, or nil without an amount or a date.
    def booking(row)
      amount, currency = charged_amount(row)
      date = parse_date(row[:date])
      return if amount.nil? || date.nil?

      date = card_booking_date(row, date) if pluggy_account.credit_card?
      { amount: round_money(amount, currency), currency: currency, date: date }
    end

    # An installment stays on the day an earlier sync booked it while Pluggy
    # says the same about it. A later read can start partway through its bill,
    # which then looks shorter than it is.
    def card_booking_date(row, date)
      booked_date, stored = booked_installments[row[:id].to_s]
      return booked_date if stored && stored.slice("bill_id", "installment", "date") == card_facts(row).merge("date" => date.iso8601)

      installments.booking_date(row, date)
    end

    def booked_installments
      @booked_installments ||= pluggy_account.booked_entries
        .where(external_id: snapshot.select { |row| card_facts(row)["installment"].to_i >= 2 }.pluck(:id))
        .pluck(:external_id, :date, Arel.sql("transactions.extra -> 'pluggy'")).to_h { |id, date, stored| [ id, [ date, stored ] ] }
    end

    # What says which bill a card's row is on.
    def card_facts(row)
      card = row[:creditCardMetadata] || {}
      { "bill_id" => card[:billId], "installment" => card[:installmentNumber] }.compact
    end

    def installments
      @installments ||= PluggyAccount::Transactions::Installments.new(snapshot)
    end

    # A purchase in another currency is booked at what the account was charged
    # for it, when Pluggy says; else in the purchase's own currency.
    def charged_amount(row)
      return [ signed(row[:amountInAccountCurrency]), account.currency ] if converted?(row)

      [ signed(row[:amount]), currency_of(row) || account.currency ]
    end

    def converted?(row)
      row[:currencyCode].present? && currency_of(row) != account.currency && parse_decimal(row[:amountInAccountCurrency]).present?
    end

    # Nil when the row has none, or one Sure does not know: an entry in that
    # one could not be shown.
    def currency_of(row)
      parse_currency(row[:currencyCode])
    end

    # In Sure, money out is positive. Pluggy signs a bank account from its
    # holder's side, where money out is negative, and a card from its bill's
    # side, where a purchase is positive (docs.pluggy.ai/docs/transactions).
    def signed(value)
      amount = parse_decimal(value)
      amount && (pluggy_account.credit_card? ? amount : -amount)
    end

    # Whether Pluggy's DEBIT or CREDIT disagrees with the amount's sign, which
    # is what the row is booked by. Reported, in case a bank signs its rows
    # the other way.
    def sign_mismatch?(row)
      amount = signed(row[:amount])
      return false if amount.nil? || amount.zero?

      row[:type] == (amount.positive? ? "CREDIT" : "DEBIT")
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
        "account_id" => pluggy_account.account_id,
        # What Reissue and Reconciler compare: the bank's own id, and the day
        # and name Pluggy gave it.
        "provider_id" => row[:providerId].presence,
        "date" => parse_date(row[:date])&.iso8601,
        "name" => transaction_name(row).first(255),
        "pending" => pending?(row),
        "merchant" => merchant_name(row),
        "category" => row[:category],
        "category_id" => row[:categoryId],
        **card_facts(row),
        **original_amount(row)
      }.compact
    end

    # What a converted purchase cost in its own currency.
    def original_amount(row)
      return {} unless converted?(row)

      { "fx_from" => row[:currencyCode], "fx_amount" => parse_decimal(row[:amount])&.then { |amount| round_money(amount, row[:currencyCode]).to_s } }
    end

    # Pluggy keeps a card's purchases pending until their bill is due. One
    # already on a bill is spending like any other, and so is the second or a
    # later installment of a purchase, so only the rest counts as pending.
    def pending?(row)
      row[:status] == "PENDING" && !(pluggy_account.credit_card? && on_a_bill?(row))
    end

    def on_a_bill?(row)
      card = row[:creditCardMetadata] || {}
      card[:billPostDate].present? || card[:installmentNumber].to_i >= 2
    end

    # PLUGGY_INCLUDE_PENDING when set, else the instance's own setting.
    def include_pending?
      override = Rails.configuration.x.pluggy.include_pending
      override.nil? ? Setting.syncs_include_pending : override
    end
end
