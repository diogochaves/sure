class Assistant::Function::AssignReadyToGoal < Assistant::Function
  include Assistant::Function::MonthResolvable
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "assign_ready_to_goal"
    end

    def description
      <<~INSTRUCTIONS
        Gives part of what is ready to assign (see get_ready_to_assign) to a
        goal: the goal earmarks the amount on a cash account, no money moves,
        and ready to assign drops by as much. Use for money left over once the
        month's categories have theirs.

        Confirm goal, account and amount with the user before calling.

        Parameters:
        - `goal` (required): goal name (case-insensitive) or id (get_goals).
        - `account` (required): name of the checking or savings account the money is in.
        - `amount` (required): in the budget currency, at most what is ready to assign.
        - `month` (optional): "YYYY-MM"; defaults to the current month.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[goal account amount],
      properties: {
        goal: { type: "string", description: "Goal name or id." },
        account: { type: "string", description: "Cash account name, exactly as listed." },
        amount: { type: "number", exclusiveMinimum: 0, description: "Amount, in the budget currency." },
        month: { type: "string", description: "Budget month, YYYY-MM. Defaults to the current month." }
      }
    )
  end

  def call(params = {})
    budget = Budget.find_or_bootstrap(family, start_date: resolve_month_start(params["month"]), user: user)
    return error("not_allowed", "This budget is read-only for you.") unless budget.editable_by?(user)
    goal = find_goal!(params["goal"])
    account = Budget::GoalAssignment.accounts_for(budget).find_by(name: params["account"].to_s.strip)
    return error("account_not_found", "Use one of: #{Budget::GoalAssignment.accounts_for(budget).pluck(:name).join(', ')}.") unless account

    Budget::GoalAssignment.new(budget: budget, goal: goal, account: account, amount: params["amount"]).apply!
    { success: true, goal: goal.name, account: account.name, amount: amount(params["amount"].to_d, budget.currency),
      ready_to_assign: amount(Budget.find(budget.id).ready_to_assign.amount, budget.currency) }
  rescue Budget::GoalAssignment::Refused => e
    error(e.reason.to_s, e.reason.to_s.humanize)
  rescue Assistant::Error => e
    error("invalid_params", e.message)
  end
end
