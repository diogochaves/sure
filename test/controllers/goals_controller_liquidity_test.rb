require "test_helper"

class GoalsControllerLiquidityTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build

    family = @user.family
    @brokerage = family.accounts.create!(name: "Renda fixa", balance: 5_000, cash_balance: 1_000, currency: "USD",
                                         accountable: Investment.new)
    security = Security.create!(ticker: "CDBLOCK", name: "CDB Lock")
    @brokerage.holdings.create!(security: security, date: Date.current, qty: 1, price: 4_000, amount: 4_000, currency: "USD")
    @unlocks_on = Date.current + 60.days
    HoldingTerm.create!(account: @brokerage, security: security, currency: "USD", locked_until: @unlocks_on)
  end

  test "shows what a goal's backing frees up today and later" do
    goal = create_goal(GoalAccount.new(account: @brokerage))

    get goal_url(goal)

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(goal, :liquidity)}" do
      assert_select "dt", text: "Available today"
      assert_select "dd", text: "$1,000"
      assert_select "dt", text: "From #{I18n.l(@unlocks_on)}"
      assert_select "dd", text: "$4,000"
      assert_select "p", text: /backs only part/, count: 0
    end
  end

  test "explains the most-liquid-first rule when a goal backs part of an account" do
    goal = create_goal(GoalAccount.new(account: @brokerage, allocated_amount: 2_500))

    get goal_url(goal)

    assert_select "##{ActionView::RecordIdentifier.dom_id(goal, :liquidity)}" do
      assert_select "dd", text: "$1,000"
      assert_select "dd", text: "$1,500"
      assert_select "p", text: /backs only part of Renda fixa/
    end
  end

  test "a goal without holding terms shows no liquidity" do
    goal = goals(:vacation_italy)

    get goal_url(goal)

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(goal, :liquidity)}", count: 0
  end

  private
    def create_goal(*goal_accounts)
      @user.family.goals.create!(name: "Reserva", target_amount: 20_000, currency: "USD", goal_accounts: goal_accounts)
    end
end
