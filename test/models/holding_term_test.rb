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

  private
    def build_term(**attributes)
      HoldingTerm.new(account: @account, security: securities(:aapl), **attributes)
    end
end
