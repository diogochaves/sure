require "test_helper"

class BudgetsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    sign_in @user
    ensure_tailwind_build
  end

  test "index redirects to the current month budget" do
    get budgets_url

    assert_redirected_to budget_path(Budget.date_to_param(Date.current))
  end

  test "show renders the budget page" do
    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
  end

  test "show renders when the budget has spending but no expected income" do
    budgets(:one).update!(budgeted_spending: 4000, expected_income: nil)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
  end

  test "show reconciles parent overage without marking shared children over budget" do
    budget = budgets(:one)
    parent_category = Category.create!(
      name: "Vehicle budget presentation",
      family: budget.family,
      color: "#4da568",
      lucide_icon: "car"
    )
    limited_category = Category.create!(
      name: "Vehicle payment presentation",
      parent: parent_category,
      family: budget.family
    )
    shared_category = Category.create!(
      name: "Vehicle fuel presentation",
      parent: parent_category,
      family: budget.family
    )
    parent_budget_category = BudgetCategory.create!(
      budget: budget,
      category: parent_category,
      budgeted_spending: 100,
      currency: "USD"
    )
    BudgetCategory.create!(
      budget: budget,
      category: limited_category,
      budgeted_spending: 80,
      currency: "USD"
    )
    shared_budget_category = BudgetCategory.create!(
      budget: budget,
      category: shared_category,
      budgeted_spending: 0,
      currency: "USD"
    )

    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.create!(category: limited_category),
      date: Date.current,
      name: "Vehicle payment expense",
      amount: 1,
      currency: "USD"
    )
    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.create!(category: parent_category),
      date: Date.current,
      name: "Vehicle parent expense",
      amount: 190.90,
      currency: "USD"
    )

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget, parent_budget_category), text: /Over by:\s*\$91\.90/
    assert_select "a[href=?]", budget_budget_category_path(budget, shared_budget_category), count: 0
  end

  # The pill, the bar and the remaining figure all read near_limit?, so a line
  # filled by bills paid early stays green on every one of them.
  test "show keeps a line filled by bills out of the near-limit state" do
    budget_category = gym_line

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget_category.budget, budget_category) do
      assert_select "*", text: I18n.t("reports.budget_performance.status.good")
      assert_select ".bg-warning, .text-yellow-500", count: 0
    end
  end

  test "show marks a line near its limit by spending outside bills" do
    budget_category = gym_line
    create_transaction(category: budget_category.category, amount: 9, date: Date.current)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget_category.budget, budget_category) do
      assert_select "*", text: I18n.t("reports.budget_performance.status.warning")
      assert_select ".bg-warning", count: 1
      assert_select ".text-yellow-500", count: 1
    end
  end

  test "show displays ring-fenced child carry on the parent card" do
    budget = budgets(:one)
    parent_category = budget.family.categories.create!(name: "Parent rollover card", color: "#4da568")
    child_category = budget.family.categories.create!(name: "Child rollover card", parent: parent_category)
    previous_budget = budget.family.budgets.create!(
      start_date: 6.months.ago.beginning_of_month.to_date,
      end_date: 6.months.ago.end_of_month.to_date,
      budgeted_spending: 20,
      expected_income: 100,
      currency: "USD"
    )
    previous_budget.budget_categories.create!(
      category: parent_category, budgeted_spending: 20, currency: "USD"
    )
    previous_budget.budget_categories.create!(
      category: child_category, budgeted_spending: 20, currency: "USD", rollover_enabled: true
    )
    parent_budget_category = budget.budget_categories.create!(
      category: parent_category, budgeted_spending: 100, currency: "USD"
    )
    budget.budget_categories.create!(
      category: child_category, budgeted_spending: 100, currency: "USD", rollover_enabled: true
    )

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", budget_budget_category_path(budget, parent_budget_category),
                  text: /\+\$20\.00 rolled over/
  end

  test "breadcrumbs include the Plan hub for preview users" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", plan_path, minimum: 1
  end

  test "renders no Plan links without preview features" do
    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", plan_path, count: 0
    assert_select "a[href=?]", budgets_path, minimum: 1
  end
  # --- Lot A3: cash on hand ---

  test "the cash panel is hidden without preview access" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_no_match I18n.t("budgets.ready_to_assign.heading"), response.body
    assert_no_match I18n.t("budgets.available_cash.heading"), response.body
  end

  test "the current month shows what is ready to assign as its one hero figure" do
    enable_preview
    # The fixture card's debt would overassign the month; this test is about the positive case.
    Budget.any_instance.stubs(:unpaid_card_spending).returns(0.to_d)
    start_date = Date.current.beginning_of_month
    budget = Budget.find_or_bootstrap(@user.family, start_date: start_date, user: @user)

    get budget_url(Budget.date_to_param(start_date))

    assert_response :success
    assert_no_match I18n.t("budgets.available_cash.heading"), response.body
    assert_select "dt", text: /#{Regexp.escape(I18n.t("budgets.ready_to_assign.held"))}/
    ready_row = css_select("dt").find { |dt| dt.text.include?(I18n.t("budgets.ready_to_assign.ready_hint")) }.parent
    assert_select ready_row, "dd.privacy-sensitive", text: /#{Regexp.escape(budget.ready_to_assign.amount_money.format)}/
    assert_select ready_row.parent, "dd.text-2xl", count: 1
  end

  test "overassigning reads as a warning, not a negative figure" do
    enable_preview
    Budget::ReadyToAssign.any_instance.stubs(:held_by_categories).returns(10_000_000.to_d)

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_select "dt", text: /#{Regexp.escape(I18n.t("budgets.ready_to_assign.overassigned"))}/
    assert_select "dd.text-warning.text-2xl", count: 1
  end

  test "goal money still in checking shows as to invest" do
    enable_preview
    Budget::ReadyToAssign.any_instance.stubs(:to_invest).returns(250.to_d)

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_select "dt", text: /#{Regexp.escape(I18n.t("budgets.ready_to_assign.to_invest_hint"))}/
  end

  test "to invest is hidden when no goal money sits idle" do
    enable_preview
    Budget::ReadyToAssign.any_instance.stubs(:to_invest).returns(0.to_d)

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_select "dt", text: /#{Regexp.escape(I18n.t("budgets.ready_to_assign.held"))}/
    assert_select "dt", text: /#{Regexp.escape(I18n.t("budgets.ready_to_assign.to_invest_hint"))}/, count: 0
  end

  test "a past month keeps the plain cash panel" do
    enable_preview
    start_date = 1.month.ago.beginning_of_month.to_date
    budget = Budget.find_or_bootstrap(@user.family, start_date: start_date, user: @user)

    get budget_url(Budget.date_to_param(start_date))

    assert_response :success
    assert_no_match I18n.t("budgets.ready_to_assign.heading"), response.body
    free_row = css_select("dt").find { |dt| dt.text.strip == I18n.t("budgets.available_cash.free") }.parent
    assert_select free_row, "dd.privacy-sensitive", text: /#{Regexp.escape(budget.free_cash_money.format)}/
    assert_select free_row, "dd.text-2xl", count: 1
  end

  private
    def enable_preview
      @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    end

    # A 100 line whose 90 bill was paid today: 90% spent, none of it outside bills.
    def gym_line
      budget = budgets(:one)
      category = budget.family.categories.create!(name: "Gym line presentation", color: "#4da568")
      pay_bill(create_bill(category: category, amount: 90, name: "Gym"), date: Date.current)
      budget.budget_categories.create!(category: category, budgeted_spending: 100, currency: "USD")
    end
end

class BudgetsControllerSharingTest < ActionDispatch::IntegrationTest
  setup do
    @family = families(:empty)
    @family.update!(personal_budgets: true)
    @owner = users(:josh)
    @viewer = users(:ann)
    @date = Date.current.beginning_of_month
  end

  test "household budget is viewable and editable by any family member" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner, household: true)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: "household" })
    assert_response :success

    patch budget_url(Budget.date_to_param(@date), params: { owner: "household" }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }
    assert_response :redirect
  end

  test "household tab is unreachable once household_budget_enabled is off, falling back to the viewer's own budget" do
    @family.update!(household_budget_enabled: false)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: "household" })

    assert_response :success
    assert_equal @viewer.id, Budget.find_by(family: @family, start_date: @date).user_id
  end

  test "a member without a BudgetShare cannot view another member's personal budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })

    # Falls back to the viewer's own budget rather than the owner's.
    assert_response :success
    assert Budget.exists?(family: @family, start_date: @date, user_id: @viewer.id)
  end

  test "a read_only BudgetShare lets the viewer see but not edit the owner's budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_only")
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })
    assert_response :success

    get edit_budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })
    assert_response :not_found

    patch budget_url(Budget.date_to_param(@date), params: { owner: @owner.id }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }
    assert_response :not_found
  end

  test "a read_write BudgetShare lets the viewer edit the owner's budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_write")
    sign_in @viewer

    patch budget_url(Budget.date_to_param(@date), params: { owner: @owner.id }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }

    assert_redirected_to budget_budget_categories_url(Budget.date_to_param(@date), owner: @owner.id)
    assert_equal 1000, Budget.find_by(family: @family, user: @owner).budgeted_spending.to_i
  end
end
