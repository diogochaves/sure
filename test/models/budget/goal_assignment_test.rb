require "test_helper"

class Budget::GoalAssignmentTest < ActiveSupport::TestCase
  setup do
    @family = families(:empty)
    @cash = Account.create!(family: @family, accountable: Depository.new, name: "Cash", currency: @family.currency, balance: 10_000)
    @budget = Budget.find_or_bootstrap(@family, start_date: Date.current).tap { |b| b.update!(budgeted_spending: 0) }
    @goal = @family.goals.create!(name: "Month ahead", target_amount: 18_000, currency: @family.currency, kind: "maintained") do |g|
      g.goal_accounts.build(account: @cash, allocated_amount: 0)
    end
  end

  test "earmarks the amount and ready to assign drops by it" do
    before = Budget.find(@budget.id).ready_to_assign.amount

    assign(4_000)

    assert_equal 4_000, @goal.goal_accounts.find_by!(account: @cash).allocated_amount
    assert_equal before - 4_000, Budget.find(@budget.id).ready_to_assign.amount
  end

  test "refuses more than is ready to assign" do
    error = assert_raises(Budget::GoalAssignment::Refused) { assign(10_001) }

    assert_equal :more_than_ready, error.reason
  end

  test "links an account the goal had no part of" do
    other = Account.create!(family: @family, accountable: Depository.new, name: "Other", currency: @family.currency, balance: 1_000)

    Budget::GoalAssignment.new(budget: Budget.find(@budget.id), goal: @goal, account: other, amount: 500).apply!

    assert_equal 500, @goal.goal_accounts.find_by!(account: other).allocated_amount
  end

  private
    def assign(amount)
      Budget::GoalAssignment.new(budget: Budget.find(@budget.id), goal: @goal, account: @cash, amount: amount).apply!
    end
end
