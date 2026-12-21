require "test_helper"

# The planning tools: goals, category targets, ready to assign, card
# installments and the extra income rule.
class Assistant::Function::PlanningToolsTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @family = @user.family
    @budget = budgets(:one)
  end

  test "registered only for preview users, and the writes left out for guests" do
    names = Assistant.function_classes(@user).map(&:name)
    assert_includes names, "get_goals"
    assert_includes names, "distribute_extra_income"

    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))
    assert_not_includes Assistant.function_classes(@user).map(&:name), "get_goals"

    guest = users(:family_admin).dup.tap { |u| u.role = "guest" }
    guest.preferences = { "preview_features_enabled" => true }
    guest_names = Assistant.function_classes(guest).map(&:name)
    assert_includes guest_names, "get_goals"
    assert_not_includes guest_names, "update_extra_income_rule"
    assert_not_includes guest_names, "set_category_target"
  end

  test "get_goals lists active goals with earmarks and the rule" do
    goals(:emergency_fund).update!(extra_share_percent: 30)

    result = tool(:GetGoals).call({})

    emergency = result[:goals].find { |g| g[:name] == "Emergency fund" }
    assert_equal 30.0, emergency[:share_percent]
    assert_equal 1000.0, emergency[:accounts].first[:earmark]
    assert_nil result[:goals].find { |g| g[:name] == "Vacation in Italy" }[:accounts].find { |a| a[:name] == accounts(:depository).name }[:earmark]
    assert_equal 70.0, result[:extra_income_rule][:unassigned_percent]
  end

  test "set_category_target sets, then get_category_targets reads it, then remove deletes it" do
    category = @family.categories.create!(name: "Car insurance", color: "#4da568")
    BudgetCategory.create!(budget: @budget, category: category, budgeted_spending: 0, currency: "USD")
    month = (@budget.start_date >> 2).strftime("%Y-%m")

    set = tool(:SetCategoryTarget).call("category" => "car insurance", "amount" => 600, "target_month" => month, "repeat_every_months" => 12)
    assert set[:success], set.inspect

    target = tool(:GetCategoryTargets).call({})[:targets].find { |t| t[:category] == "Car insurance" }
    assert_equal [ 600.0, month, 12, 200.0, :underfunded ], target.values_at(:amount, :due_month, :repeat_every_months, :needed_this_month, :status)

    assert tool(:SetCategoryTarget).call("category" => "Car insurance", "remove" => true)[:success]
    assert_nil category.reload.target
  end

  test "set_category_target refuses a bad month" do
    category = @family.categories.create!(name: "Car insurance", color: "#4da568")

    result = tool(:SetCategoryTarget).call("category" => category.name, "amount" => 10, "target_month" => "next year")

    assert_equal "invalid_params", result[:error]
  end

  test "get_ready_to_assign mirrors the budget panel and refuses past months" do
    result = tool(:GetReadyToAssign).call({})
    ready = @budget.ready_to_assign
    assert_equal ready.amount.round(2).to_f, result[:ready_to_assign]
    assert_equal ready.to_invest.round(2).to_f, result[:to_invest]
    assert_equal ready.assigned_to_later_months.round(2).to_f, result[:assigned_to_later_months]
    assert_equal Date.current.next_month.strftime("%Y-%m"), result[:next_month][:month]
    assert_includes [ true, false ], result[:next_month][:covered]

    assert_equal "past_month", tool(:GetReadyToAssign).call("month" => (Date.current << 2).strftime("%Y-%m"))[:error]
  end

  test "get_upcoming_installments groups card installments" do
    create_transaction(account: accounts(:credit_card), name: "Laptop 2/3", amount: 300, currency: "USD", date: Date.current.next_month.change(day: 15))
    create_transaction(account: accounts(:credit_card), name: "Laptop 3/3", amount: 300, currency: "USD", date: (Date.current >> 2).change(day: 15))

    result = tool(:GetUpcomingInstallments).call("monthly_yield_percent" => 1)

    laptop = result[:purchases].sole
    assert_equal [ "Laptop", 2, 600.0, 1.5, 1.5 ], laptop.values_at(:name, :remaining_count, :remaining_amount, :average_months_ahead, :breakeven_discount_percent)
    assert_equal 600.0, result[:total]
  end

  test "update_extra_income_rule changes only the goals passed and refuses over 100" do
    goals(:vacation_italy).update!(extra_share_percent: 50)

    result = tool(:UpdateExtraIncomeRule).call("goals" => [ { "goal" => "emergency fund", "refill_position" => 1, "share_percent" => 20 } ])
    assert result[:success], result.inspect
    assert_equal [ 1, 20 ], goals(:emergency_fund).reload.values_at(:extra_refill_position, :extra_share_percent)
    assert_equal 50, goals(:vacation_italy).reload.extra_share_percent
    assert_equal 30.0, result[:unassigned_percent]

    over = tool(:UpdateExtraIncomeRule).call("goals" => [ { "goal" => "Emergency fund", "share_percent" => 60 } ])
    assert_equal "over_hundred", over[:error]
    assert_equal 20, goals(:emergency_fund).reload.extra_share_percent

    cleared = tool(:UpdateExtraIncomeRule).call("goals" => [ { "goal" => "Emergency fund", "share_percent" => nil } ])
    assert cleared[:success]
    assert_nil goals(:emergency_fund).reload.extra_share_percent
  end

  test "distribute_extra_income previews, applies once on request, and undoes" do
    goals(:emergency_fund).update!(extra_share_percent: 50)
    entry = create_transaction(account: accounts(:depository), name: "Bonus", amount: -1_000, currency: "USD")
    link = goals(:emergency_fund).goal_accounts.find_by!(account: accounts(:depository))

    preview = tool(:DistributeExtraIncome).call("transaction_id" => entry.id)
    assert preview[:preview]
    assert_equal 500.0, preview[:lines].find { |l| l[:goal] == "Emergency fund" }[:amount]
    assert_equal 1000, link.reload.allocated_amount, "a preview writes nothing"

    assert tool(:DistributeExtraIncome).call("transaction_id" => entry.id, "apply" => true)[:success]
    assert_equal 1500, link.reload.allocated_amount
    assert_equal "already_distributed", tool(:DistributeExtraIncome).call("transaction_id" => entry.id, "apply" => true)[:error]

    assert tool(:DistributeExtraIncome).call("transaction_id" => entry.id, "undo" => true)[:success]
    assert_equal 1000, link.reload.allocated_amount
  end

  test "distribute_extra_income refuses an outflow and an unknown id" do
    outflow = create_transaction(account: accounts(:depository), amount: 50, currency: "USD")

    assert_equal "not_distributable", tool(:DistributeExtraIncome).call("transaction_id" => outflow.id)[:error]
    assert_equal "not_found", tool(:DistributeExtraIncome).call("transaction_id" => SecureRandom.uuid)[:error]
  end

  test "create_goal can make a maintained reserve" do
    result = Assistant::Function::CreateGoal.new(@user).call(
      "name" => "Month ahead", "target_amount" => 18_000, "linked_account_names" => [ accounts(:depository).name ],
      "earmarks" => { accounts(:depository).name => 100 }, "kind" => "maintained"
    )

    assert result[:success], result.inspect
    assert_equal "maintained", @family.goals.find_by!(name: "Month ahead").kind
  end

  test "assign_ready_to_goal earmarks what is ready to assign" do
    Budget::ReadyToAssign.any_instance.stubs(:amount).returns(5_000.to_d)
    link = goals(:emergency_fund).goal_accounts.find_by!(account: accounts(:depository))

    result = tool(:AssignReadyToGoal).call("goal" => "Emergency fund", "account" => accounts(:depository).name, "amount" => 250)

    assert result[:success], result.inspect
    assert_equal 1_250, link.reload.allocated_amount
  end

  test "create_goal reads a zero earmark as a fixed, empty one" do
    other = Account.create!(family: @family, accountable: Depository.new, name: "Spare", currency: "USD", balance: 1_000)

    result = Assistant::Function::CreateGoal.new(@user).call(
      "name" => "Buffer", "target_amount" => 500, "linked_account_names" => [ "Spare" ], "earmarks" => { "Spare" => 0 }
    )

    assert result[:success], result.inspect
    assert_equal 0, @family.goals.find_by!(name: "Buffer").goal_accounts.find_by!(account: other).allocated_amount
  end

  private
    def tool(name)
      Assistant::Function.const_get(name).new(@user)
    end
end
