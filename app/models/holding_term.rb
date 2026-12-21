# The redemption terms of one position (a security in one account), as the
# provider reports them on each sync, plus the user's liquidity override.
#
# Holdings are dated snapshots that the materializer rebuilds, so terms that
# describe the position rather than a day live here, one row per account and
# security. A sync rewrites the provider's fields and never the override.
class HoldingTerm < ApplicationRecord
  LIQUIDITY_OVERRIDES = %w[daily at_maturity].freeze

  # Provider fields a sync replaces. The override is deliberately absent.
  PROVIDER_ATTRIBUTES = %i[
    maturity_date locked_until net_redeemable_amount net_redeemable_on currency
    rate_index rate_index_percent fixed_annual_rate tax_exempt source
    purchase_date issue_date amount_original amount_profit income_tax_amount iof_amount
    investment_type investment_subtype
  ].freeze

  # Positions whose redemption before maturity is a sale at the market price
  # rather than at the yield accrued so far: Tesouro Direto, and bonds paying
  # a prefixed or inflation-linked rate. Post-fixed CDI/Selic paper is
  # redeemed at its accrued value.
  MARKED_TO_MARKET_SUBTYPES = %w[TREASURY].freeze
  MARKED_TO_MARKET_RATE_INDEXES = %w[PRE PREFIXADO PREFIXED FIXED IPCA IGPM IGP-M].freeze

  belongs_to :account
  belongs_to :security

  validates :security_id, uniqueness: { scope: :account_id }
  validates :liquidity_override, inclusion: { in: LIQUIDITY_OVERRIDES }, allow_nil: true

  # Writes the provider's current view of a position's terms. Fields the
  # provider omits are cleared, so the row is a snapshot of what it reports;
  # the user's override is kept.
  def self.record!(account:, security:, **attributes)
    unknown = attributes.keys - PROVIDER_ATTRIBUTES
    raise ArgumentError, "unknown holding term attributes: #{unknown.join(', ')}" if unknown.any?

    values = PROVIDER_ATTRIBUTES.index_with { |key| attributes[key] }
    retried = false
    begin
      term = find_or_initialize_by(account: account, security: security)
      term.update!(values)
      term
    rescue ActiveRecord::RecordNotUnique
      raise if retried
      retried = true
      retry
    end
  end

  # The first day the position can be redeemed without penalty: today when it
  # is redeemable now, a later date when it is locked until then, or nil when
  # it is locked with no known date (an "at maturity" override on a position
  # with no maturity date).
  #
  # With no override, a position is redeemable unless a lock-up date lies
  # ahead. "daily" makes it redeemable today whatever the provider says;
  # "at_maturity" locks it until its maturity date.
  def redeemable_on(today = Date.current)
    case liquidity_override
    when "daily"
      today
    when "at_maturity"
      maturity_date && [ maturity_date, today ].max
    else
      locked_until && locked_until > today ? locked_until : today
    end
  end

  def redeemable_today?(today = Date.current)
    redeemable_on(today) == today
  end

  def overridden?
    liquidity_override.present?
  end

  def net_redeemable_money
    Money.new(net_redeemable_amount, currency.presence || account.currency) if net_redeemable_amount
  end

  def fixed_income?
    investment_type == "FIXED_INCOME"
  end

  def marked_to_market?
    MARKED_TO_MARKET_SUBTYPES.include?(investment_subtype) || MARKED_TO_MARKET_RATE_INDEXES.include?(rate_index)
  end

  # Income tax counts from the purchase. A position bought at issue, the usual
  # case for a CDB, shares that date, so the issue date stands in when the
  # provider omits the purchase; a bond bought later on the secondary market
  # would then read as held longer than it was.
  def tax_start_date
    purchase_date || issue_date
  end

  def tax_start_estimated?
    purchase_date.nil? && issue_date.present?
  end

  # The taxes a fixed-income redemption pays today; nil for any other kind of
  # position, which these tables do not cover.
  def fixed_income_tax(today = Date.current)
    FixedIncomeTax.new(start_date: tax_start_date, tax_exempt: tax_exempt, today: today) if fixed_income?
  end

  # What redeeming today costs: the gross value less what the redemption
  # would pay out. Nil without a net figure, across currencies, or when the
  # net exceeds the gross (the two were reported at different times).
  def redemption_cost_money(gross_money)
    net = net_redeemable_money
    return nil unless gross_money && net && gross_money.currency == net.currency

    cost = gross_money - net
    cost unless cost.negative?
  end

  # The profit so far, as reported, or the gross value less what was
  # invested when only that is known.
  def profit_money(gross_money)
    return nil unless gross_money

    profit = amount_profit || (gross_money.amount - amount_original if amount_original)
    Money.new(profit, gross_money.currency) if profit
  end

  # The redemption cost as a percentage of the profit, when there is one.
  def redemption_cost_percent_of_profit(gross_money)
    cost = redemption_cost_money(gross_money)
    profit = profit_money(gross_money)
    return nil unless cost && profit&.positive?

    cost.amount / profit.amount * 100
  end
end
