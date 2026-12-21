require "test_helper"

# YNAB's "cover overspending" from the category drawer, through the existing move.
class BudgetCategories::CoverTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @budget = budgets(:one)
    @family = @budget.family
    @dining = envelope("Dining", 100)
    @travel = envelope("Travel", 500)
    create_transaction(account: accounts(:depository), category: @dining.category, amount: 160, currency: "USD", date: @budget.start_date)
  end

  test "an overspent category lists where it can be covered from" do
    sources = BudgetCategory.find(@dining.id).cover_sources

    assert_equal 60, BudgetCategory.find(@dining.id).overspent_amount
    assert_includes sources.map(&:first), @travel
    assert_equal 500, sources.find { |s, _| s == @travel }.last
  end

  test "the drawer offers to cover it, and the move goes back where it came from" do
    get budget_budget_category_path(@budget, @dining)
    assert_select "form[action=?] select[name=from_id]", move_budget_budget_categories_path(@budget)

    post move_budget_budget_categories_path(@budget), params: { from_id: @travel.id, to_id: @dining.id, budget_category_move: { amount: 60 } },
                                                  headers: { "HTTP_REFERER" => budget_url(@budget) }

    assert_redirected_to budget_url(@budget)
    assert_equal 160, @dining.reload.budgeted_spending
    assert_equal 440, @travel.reload.budgeted_spending
  end

  test "a category within budget offers nothing" do
    assert_empty BudgetCategory.find(@travel.id).cover_sources
  end

  private
    def envelope(name, amount)
      category = @family.categories.create!(name: name, color: "#4da568")
      BudgetCategory.create!(budget: @budget, category: category, budgeted_spending: amount, currency: "USD")
    end
end
