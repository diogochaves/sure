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
  ].freeze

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
end
