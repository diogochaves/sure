class Assistant::Function::GetReadyToAssign < Assistant::Function
  include Assistant::Function::MonthResolvable
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "get_ready_to_assign"
    end

    def description
      <<~INSTRUCTIONS
        Says how much of the money in cash accounts still has no job: cash in
        checking and savings, minus goal earmarks on those accounts, minus
        what the current month's categories still hold (allocation plus
        rollover minus spending, per envelope), minus what later months'
        budgets have already assigned, minus what the credit cards owe for
        spending already counted (`card_payments`, future installments
        aside), equals ready to assign. It is one pool,
        the same for every open month. Negative means the budget promised more
        than there is (overassigned).

        `age_of_money_days` is YNAB's age of money: how long, on average, the
        money behind the last 10 spendings had been in the accounts.

        `next_month` says whether the month after the current one is already
        paid for by cash in hand ("a month ahead"): `gap` is what is missing;
        before it is budgeted, `needed` is the current month's plan.

        `to_invest` is goal money still sitting in non-interest-bearing cash
        accounts, waiting to be moved to where the goal is invested.

        Parameters:
        - `month` (optional): "YYYY-MM" or "MMM-YYYY". Defaults to the current month; past months are refused.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(properties: {
      month: { type: "string", description: "Budget month in YYYY-MM or MMM-YYYY format. Defaults to the current month." }
    })
  end

  def call(params = {})
    start_date = resolve_month_start(params["month"])
    return error("invalid_month", "No budget exists (or can be created) for that month.") unless Budget.budget_date_valid?(start_date, family: family)

    budget = Budget.find_or_bootstrap(family, start_date: start_date, user: user)
    return error("past_month", "Ready to assign is only meaningful for the current and future months.") unless budget.current_or_future?

    ready = budget.ready_to_assign
    {
      month: budget.to_param,
      currency: budget.currency,
      cash: amount(ready.cash, budget.currency),
      earmarked_for_goals: amount(ready.earmarked_for_goals, budget.currency),
      held_by_categories: amount(ready.held_by_categories, budget.currency),
      ready_to_assign: amount(ready.amount, budget.currency),
      overassigned: ready.overassigned?,
      to_invest: amount(ready.to_invest, budget.currency),
      assigned_to_later_months: amount(ready.assigned_to_later_months, budget.currency),
      card_payments: amount(ready.card_payments, budget.currency),
      age_of_money_days: budget.age_of_money,
      next_month: {
        month: ready.next_month.start_date.strftime("%Y-%m"),
        budgeted: ready.next_month.budgeted,
        needed: amount(ready.next_month.needed, budget.currency),
        gap: amount(ready.next_month.gap, budget.currency),
        covered: ready.next_month.covered?
      }
    }
  rescue Assistant::Error => e
    error("invalid_params", e.message)
  end
end
