require "test_helper"

class BudgetCategories::TargetFundingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @budget = budgets(:one)
    @family = @budget.family
    @insurance = category_with_target("Car insurance", 600)
    @tax = category_with_target("Car tax", 300)
  end

  test "the editor offers it when targets want more" do
    get budget_budget_categories_path(@budget)

    assert_select "form[action=?]", fund_targets_budget_budget_categories_path(@budget)
  end

  test "budgets every underfunded target's need in one go" do
    post fund_targets_budget_budget_categories_path(@budget)

    assert_equal 200, @insurance.reload.budgeted_spending
    assert_equal 100, @tax.reload.budgeted_spending
    assert_equal I18n.t("budget_categories.target_fundings.create.success", count: 2), flash[:notice]
  end

  test "a category already covered is left alone" do
    @tax.update!(budgeted_spending: 150)

    post fund_targets_budget_budget_categories_path(@budget)

    assert_equal 150, @tax.reload.budgeted_spending
  end

  private
    def category_with_target(name, amount)
      category = @family.categories.create!(name: name, color: "#4da568")
      category.create_target!(amount: amount, currency: "USD", target_date: @budget.start_date >> 2)
      BudgetCategory.create!(budget: @budget, category: category, budgeted_spending: 0, currency: "USD")
    end
end
