require "test_helper"

class HoldingTermTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:investment)
    @today = Date.current
  end

  test "is redeemable today with no lock-up date" do
    term = build_term(locked_until: nil, maturity_date: @today + 2.years)

    assert term.redeemable_today?
    assert_equal @today, term.redeemable_on
  end

  test "is redeemable today once the lock-up date has passed" do
    assert build_term(locked_until: @today - 1.day).redeemable_today?
    assert build_term(locked_until: @today).redeemable_today?, "a lock-up ending today no longer holds"
  end

  test "is locked until a lock-up date that lies ahead" do
    term = build_term(locked_until: @today + 30.days, maturity_date: @today + 1.year)

    assert_not term.redeemable_today?
    assert_equal @today + 30.days, term.redeemable_on
  end

  test "a daily override makes a locked position redeemable today" do
    term = build_term(locked_until: @today + 30.days, liquidity_override: "daily")

    assert term.redeemable_today?
  end

  test "an at-maturity override locks the position until its maturity date" do
    term = build_term(locked_until: nil, maturity_date: @today + 1.year, liquidity_override: "at_maturity")

    assert_not term.redeemable_today?
    assert_equal @today + 1.year, term.redeemable_on
  end

  test "an at-maturity override is redeemable once the maturity date has passed" do
    assert build_term(maturity_date: @today - 1.day, liquidity_override: "at_maturity").redeemable_today?
  end

  test "an at-maturity override with no maturity date is locked with no known date" do
    term = build_term(maturity_date: nil, liquidity_override: "at_maturity")

    assert_nil term.redeemable_on
    assert_not term.redeemable_today?
  end

  test "rejects an unknown override" do
    assert_not build_term(liquidity_override: "weekly").valid?
  end

  test "record! replaces the provider's fields and keeps the user's override" do
    HoldingTerm.create!(account: @account, security: securities(:aapl), locked_until: @today + 10.days,
                        rate_index: "CDI", rate_index_percent: 100, liquidity_override: "at_maturity")

    term = HoldingTerm.record!(account: @account, security: securities(:aapl), source: "pluggy",
                               maturity_date: @today + 1.year, net_redeemable_amount: 1000, currency: "BRL")

    assert_equal 1, HoldingTerm.where(account: @account, security: securities(:aapl)).count
    assert_equal "at_maturity", term.reload.liquidity_override
    assert_equal @today + 1.year, term.maturity_date
    assert_nil term.locked_until, "a lock-up the provider no longer reports is cleared"
    assert_nil term.rate_index
    assert_equal Money.new(1000, "BRL"), term.net_redeemable_money
  end

  test "record! refuses the override and unknown attributes" do
    assert_raises(ArgumentError) do
      HoldingTerm.record!(account: @account, security: securities(:aapl), liquidity_override: "daily")
    end
  end

  test "every dated row of a position reads the same terms" do
    term = HoldingTerm.create!(account: @account, security: securities(:aapl), maturity_date: @today + 1.year)

    assert_equal term, holdings(:one).holding_term
    assert_equal term, holdings(:two).holding_term
  end

  test "redeeming today costs the gross value less the net payout" do
    term = build_term(net_redeemable_amount: 1_040.5, currency: "BRL", amount_profit: 52.3)
    gross = Money.new(1_052.3, "BRL")

    assert_equal Money.new(11.8, "BRL"), term.redemption_cost_money(gross)
    assert_in_delta 22.56, term.redemption_cost_percent_of_profit(gross), 0.01
  end

  test "the profit falls back to the gross value less what was invested" do
    term = build_term(net_redeemable_amount: 1_040, currency: "BRL", amount_original: 1_000)

    assert_equal Money.new(52, "BRL"), term.profit_money(Money.new(1_052, "BRL"))
  end

  test "no redemption cost without a net figure, across currencies, or above the gross" do
    gross = Money.new(1_000, "BRL")

    assert_nil build_term(currency: "BRL").redemption_cost_money(gross)
    assert_nil build_term(net_redeemable_amount: 900, currency: "USD").redemption_cost_money(gross)
    assert_nil build_term(net_redeemable_amount: 1_010, currency: "BRL").redemption_cost_money(gross)
  end

  test "no share of the profit when the profit is unknown or not positive" do
    gross = Money.new(1_000, "BRL")

    assert_nil build_term(net_redeemable_amount: 990, currency: "BRL").redemption_cost_percent_of_profit(gross)
    assert_nil build_term(net_redeemable_amount: 990, currency: "BRL", amount_profit: -5).redemption_cost_percent_of_profit(gross)
  end

  test "taxes count from the purchase, or the issue date when the purchase is unknown" do
    bought = build_term(investment_type: "FIXED_INCOME", purchase_date: @today - 200, issue_date: @today - 400)
    issued = build_term(investment_type: "FIXED_INCOME", issue_date: @today - 400)

    assert_equal 20.0, bought.fixed_income_tax.income_tax_rate
    assert_not bought.tax_start_estimated?
    assert_equal 17.5, issued.fixed_income_tax.income_tax_rate
    assert issued.tax_start_estimated?
  end

  test "only fixed income gets the fixed-income tax tables" do
    assert_nil build_term(investment_type: "EQUITY", purchase_date: @today - 10).fixed_income_tax
    assert_nil build_term(purchase_date: @today - 10).fixed_income_tax
    assert build_term(investment_type: "FIXED_INCOME", tax_exempt: true).fixed_income_tax.exempt?
  end

  test "treasury, prefixed and inflation-linked bonds are marked to market" do
    assert build_term(investment_subtype: "TREASURY", rate_index: "SELIC").marked_to_market?
    assert build_term(rate_index: "PRE").marked_to_market?
    assert build_term(rate_index: "IPCA").marked_to_market?
    assert_not build_term(investment_subtype: "CDB", rate_index: "CDI").marked_to_market?
  end

  private
    def build_term(**attributes)
      HoldingTerm.new(account: @account, security: securities(:aapl), **attributes)
    end
end
