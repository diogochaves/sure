# frozen_string_literal: true

class PluggyAccount::Investments::HoldingsProcessor
  include PluggyAccount::DataHelpers
  include PluggyAccount::Investments::DataHelpers

  def initialize(pluggy_account)
    @pluggy_account = pluggy_account
  end

  def process
    holdings = @pluggy_account.raw_holdings_payload || []
    return if holdings.blank?

    holdings.each do |holding_data|
      process_holding(holding_data.with_indifferent_access)
    rescue => e
      Rails.logger.error "PluggyAccount::Investments::HoldingsProcessor - #{e.class}: #{e.message}"
    end
  end

  private

    def account
      @pluggy_account.current_account
    end

    def import_adapter
      @import_adapter ||= Account::ProviderImportAdapter.new(account)
    end

    def process_holding(data)
      # Pluggy uses `code`/`isin` for tickered securities. Fixed-income holdings
      # (CDB/LCI/LCA) carry neither, so fall back to the per-holding `id` as a
      # unique Security key -- their shared `name`/`issuer` would otherwise
      # collide and collapse the distinct positions into one.
      ticker = data[:code] || data[:isin] || data[:id]
      return if ticker.blank?

      security = resolve_security(ticker, data)
      return unless security

      quantity = parse_decimal(data[:quantity])

      # Pluggy never sends a `price` field. The per-unit price is `value`
      # (quantity * value == amount for both stocks and fixed-income). Keep
      # `price` as a defensive fallback for any future payload variant.
      price = parse_decimal(data[:value]) || parse_decimal(data[:price])
      return if quantity.nil? || price.nil?

      # Prefer the provider's reported total; fall back to quantity * price.
      amount = parse_decimal(data[:amount]) || (quantity * price)

      currency = (data[:currencyCode] || account.currency).to_s.upcase

      holding = import_adapter.import_holding(
        security: security,
        quantity: quantity,
        amount: amount,
        currency: currency,
        date: Date.current,
        price: price,
        account_provider_id: @pluggy_account.account_provider&.id,
        source: "pluggy",
        delete_future_holdings: false
      )

      import_terms(holding, data, currency) if holding.is_a?(Holding)
    end

    # Pluggy's fixed-income terms. `gracePeriodDate` ends the lock-up;
    # `amountWithdrawal` is what a redemption today would pay, net of income
    # tax (`taxes`) and IOF (`taxes2`), and `balance` the net balance when it
    # is missing. `rate` is a percentage of the `rateType` index (110 for
    # 110% of CDI) and `fixedAnnualRate` the fixed part (5.5 in IPCA + 5.5%,
    # or the whole rate of a prefixed bond). `amountOriginal` is what was
    # invested and `amountProfit` the gross profit so far; `purchaseDate`
    # starts the income-tax and IOF clocks, with `issueDate` as a fallback.
    def import_terms(holding, data, currency)
      net = parse_decimal(data[:amountWithdrawal]) || parse_decimal(data[:balance])

      import_adapter.import_holding_terms(
        holding: holding,
        source: "pluggy",
        maturity_date: parse_date(data[:dueDate]),
        locked_until: parse_date(data[:gracePeriodDate]),
        net_redeemable_amount: net,
        net_redeemable_on: (Date.current if net),
        currency: currency,
        rate_index: data[:rateType].presence&.to_s&.upcase,
        rate_index_percent: parse_decimal(data[:rate]),
        fixed_annual_rate: parse_decimal(data[:fixedAnnualRate]),
        tax_exempt: ActiveModel::Type::Boolean.new.cast(data[:taxExempt]),
        purchase_date: parse_date(data[:purchaseDate]),
        issue_date: parse_date(data[:issueDate]),
        amount_original: parse_decimal(data[:amountOriginal]),
        amount_profit: parse_decimal(data[:amountProfit]),
        income_tax_amount: parse_decimal(data[:taxes]),
        iof_amount: parse_decimal(data[:taxes2]),
        investment_type: data[:type].presence&.to_s&.upcase,
        investment_subtype: data[:subtype].presence&.to_s&.upcase
      )
    end
end
