require "test_helper"

class BudgetCategories::TargetsControllerTest < ActionDispatch::IntegrationTest
  include ActionView::RecordIdentifier

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user

    @budget = budgets(:one)
    @family = @budget.family
    @category = @family.categories.create!(name: "Car insurance", color: "#4da568")
    @budget_category = BudgetCategory.create!(budget: @budget, category: @category, budgeted_spending: 0, currency: "USD")
  end

  test "redirects users without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get new_budget_budget_category_target_path(@budget, @budget_category)

    assert_redirected_to root_path
    assert_match(/preview/i, flash[:alert])
  end

  test "budget pages leave targets out for users without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get budget_budget_categories_path(@budget)

    assert_response :success
    assert_select "a[href='#{new_budget_budget_category_target_path(@budget, @budget_category)}']", count: 0
  end

  test "new renders the target dialog" do
    get new_budget_budget_category_target_path(@budget, @budget_category)

    assert_response :success
    assert_select "input[name='category_target[target_date]'][type=month]"
    assert_select "select[name='category_target[repeat_every_months]']"
  end

  test "new sends a category that already has a target to its edit dialog" do
    target = @category.create_target!(amount: 700, currency: "USD", target_date: "2027-02")

    get new_budget_budget_category_target_path(@budget, @budget_category)

    assert_redirected_to edit_budget_budget_category_target_path(@budget, @budget_category)
    assert CategoryTarget.exists?(target.id)
  end

  test "create saves a target on the category in the budget's currency" do
    assert_difference -> { CategoryTarget.count }, 1 do
      post budget_budget_category_target_path(@budget, @budget_category),
           params: { category_target: { amount: "700", target_date: "2027-02", repeat_every_months: "12" } },
           headers: { "HTTP_REFERER" => budget_budget_categories_url(@budget) },
           as: :turbo_stream
    end

    assert_response :success
    assert_match budget_budget_categories_path(@budget), response.body

    target = @category.reload.target
    assert_equal 700, target.amount
    assert_equal "USD", target.currency
    assert_equal Date.new(2027, 2, 1), target.target_date
    assert_equal 12, target.repeat_every_months
  end

  test "create re-renders the dialog when the target is invalid" do
    assert_no_difference -> { CategoryTarget.count } do
      post budget_budget_category_target_path(@budget, @budget_category),
           params: { category_target: { amount: "0", target_date: "" } }
    end

    assert_response :unprocessable_entity
  end

  test "update and destroy change the category's target" do
    @category.create_target!(amount: 700, currency: "USD", target_date: "2027-02")

    patch budget_budget_category_target_path(@budget, @budget_category),
          params: { category_target: { amount: "900", target_date: "2027-03", repeat_every_months: "" } }

    assert_redirected_to budget_budget_categories_path(@budget)
    assert_equal 900, @category.target.reload.amount
    assert_equal Date.new(2027, 3, 1), @category.target.target_date

    assert_difference -> { CategoryTarget.count }, -1 do
      delete budget_budget_category_target_path(@budget, @budget_category)
    end
  end

  test "index shows what the month needs and offers to budget it" do
    @category.create_target!(amount: 600, currency: "USD", target_date: @budget.start_date >> 2)

    get budget_budget_categories_path(@budget)

    assert_response :success
    assert_select "##{dom_id(@budget_category, :form)}" do
      assert_select "*", text: /\$200\.00 needed this month/
      assert_select "form[action='#{fund_budget_budget_category_target_path(@budget, @budget_category)}']"
    end
  end

  test "show lists the target in the category drawer" do
    @category.create_target!(amount: 600, currency: "USD", target_date: @budget.start_date >> 2)

    get budget_budget_category_path(@budget, @budget_category)

    assert_response :success
    assert_select "dd", text: /\$200\.00/
    assert_select "form[action^='#{fund_budget_budget_category_target_path(@budget, @budget_category)}']"
  end

  test "the budget overview card shows the target" do
    @budget_category.update!(budgeted_spending: 100)
    @category.create_target!(amount: 600, currency: "USD", target_date: @budget.start_date >> 2)

    get budget_path(@budget)

    assert_response :success
    assert_select "##{dom_id(@budget_category)}", text: /\$200\.00 needed this month/
  end

  test "the budget overview card leaves the target out without preview access" do
    @budget_category.update!(budgeted_spending: 100)
    @category.create_target!(amount: 600, currency: "USD", target_date: @budget.start_date >> 2)
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get budget_path(@budget)

    assert_response :success
    assert_select "##{dom_id(@budget_category)}", text: /needed this month/, count: 0
  end

  test "fund sets this month's allocation to what the target needs" do
    @category.create_target!(amount: 600, currency: "USD", target_date: @budget.start_date >> 2)

    post fund_budget_budget_category_target_path(@budget, @budget_category), as: :turbo_stream

    assert_response :success
    assert_equal 200, @budget_category.reload.budgeted_spending
    assert_select "turbo-stream[action=replace][target='#{dom_id(@budget_category, :form)}']"
  end

  test "fund leaves a month that already covers the target alone" do
    @category.create_target!(amount: 600, currency: "USD", target_date: @budget.start_date >> 2)
    @budget_category.update!(budgeted_spending: 250)

    post fund_budget_budget_category_target_path(@budget, @budget_category, format: :html)

    assert_redirected_to budget_path(@budget)
    assert_equal 250, @budget_category.reload.budgeted_spending
  end

  test "cannot reach a budget category from another member's personal budget" do
    @family.update!(personal_budgets: true)
    other_budget = Budget.find_or_bootstrap(@family, start_date: @budget.start_date, user: users(:family_member))
    other_budget_category = other_budget.budget_categories.find_by!(category: @category)

    post budget_budget_category_target_path(@budget, other_budget_category),
         params: { category_target: { amount: "700", target_date: "2027-02" } }

    assert_response :not_found
    assert_nil @category.reload.target
  end
end
