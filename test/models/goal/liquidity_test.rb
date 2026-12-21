require "test_helper"

class Goal::LiquidityTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @today = Date.current
    @brokerage = @family.accounts.create!(name: "Renda fixa", balance: 10_000, cash_balance: 1_000, currency: "USD",
                                          accountable: Investment.new)
    @daily = add_holding("DAILY1", 3_000)
    @locked = add_holding("LOCK30", 2_000, locked_until: @today + 30.days, maturity_date: @today + 2.years)
    @at_maturity = add_holding("MAT400", 4_000, maturity_date: @today + 400.days, liquidity_override: "at_maturity")
  end

  test "a whole-account goal splits the account by when each holding can be redeemed" do
    liquidity = goal_with(GoalAccount.new(account: @brokerage)).liquidity

    assert liquidity.any?
    assert_equal Money.new(4_000, "USD"), liquidity.available_today_money, "cash plus the redeemable holding"
    assert_equal [ [ @today + 30.days, Money.new(2_000, "USD") ], [ @today + 400.days, Money.new(4_000, "USD") ] ],
                 liquidity.later_tranches.map { |t| [ t.available_on, t.money ] }
    assert_empty liquidity.partially_backed_accounts
  end

  test "a partial earmark is counted against the most liquid money first" do
    liquidity = goal_with(GoalAccount.new(account: @brokerage, allocated_amount: 5_000)).liquidity

    assert_equal Money.new(4_000, "USD"), liquidity.available_today_money
    assert_equal [ [ @today + 30.days, Money.new(1_000, "USD") ] ],
                 liquidity.later_tranches.map { |t| [ t.available_on, t.money ] }
    assert_equal [ @brokerage ], liquidity.partially_backed_accounts
  end

  test "an earmark the liquid money covers is all available today" do
    liquidity = goal_with(GoalAccount.new(account: @brokerage, allocated_amount: 3_500)).liquidity

    assert_equal Money.new(3_500, "USD"), liquidity.available_today_money
    assert_empty liquidity.later_tranches
  end

  test "depository backing counts as available today" do
    liquidity = goal_with(GoalAccount.new(account: @brokerage), GoalAccount.new(account: accounts(:depository), allocated_amount: 500)).liquidity

    assert_equal Money.new(4_500, "USD"), liquidity.available_today_money
  end

  test "a lock-up that has passed or a daily override counts today" do
    HoldingTerm.find_by!(account: @brokerage, security: @locked.security).update!(liquidity_override: "daily")

    liquidity = goal_with(GoalAccount.new(account: @brokerage)).liquidity

    assert_equal Money.new(6_000, "USD"), liquidity.available_today_money
  end

  test "a holding locked to a maturity it does not report has no date" do
    HoldingTerm.find_by!(account: @brokerage, security: @at_maturity.security).update!(maturity_date: nil)

    tranches = goal_with(GoalAccount.new(account: @brokerage)).liquidity.later_tranches

    assert_equal [ @today + 30.days, nil ], tranches.map(&:available_on)
  end

  test "a goal with no holding terms has nothing to tell" do
    assert_not goals(:vacation_italy).liquidity.any?
  end

  private
    def add_holding(ticker, amount, **terms)
      security = Security.create!(ticker: ticker, name: ticker)
      holding = @brokerage.holdings.create!(security: security, date: @today, qty: 1, price: amount, amount: amount, currency: "USD")
      HoldingTerm.create!(account: @brokerage, security: security, currency: "USD", **terms)
      holding
    end

    def goal_with(*goal_accounts)
      @family.goals.create!(name: "Reserva", target_amount: 20_000, currency: "USD", goal_accounts: goal_accounts)
    end
end
