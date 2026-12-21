require "test_helper"

class Budgets::GoalAssignmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @budget = budgets(:one)
    Budget::ReadyToAssign.any_instance.stubs(:amount).returns(5_000.to_d)
  end

  test "new offers goals and cash accounts" do
    get new_budget_goal_assignment_path(@budget)

    assert_response :success
    assert_select "select[name=goal_id] option", minimum: 1
    assert_select "select[name=account_id] option[value=?]", accounts(:depository).id
  end

  test "create earmarks and goes back to the budget" do
    goal = goals(:emergency_fund)
    link = goal.goal_accounts.find_by!(account: accounts(:depository))

    post budget_goal_assignment_path(@budget), params: { goal_id: goal.id, account_id: accounts(:depository).id, amount: "300" }

    assert_redirected_to budget_path(@budget)
    assert_equal 1_300, link.reload.allocated_amount
  end

  test "a whole-account goal is refused with a reason" do
    post budget_goal_assignment_path(@budget), params: { goal_id: goals(:vacation_italy).id, account_id: accounts(:depository).id, amount: "300" }

    assert_equal I18n.t("budgets.goal_assignments.refused.whole_account"), flash[:alert]
  end
end
