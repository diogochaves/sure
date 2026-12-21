class Assistant::Function::GetCategoryTargets < Assistant::Function
  include Assistant::Function::MonthResolvable
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "get_category_targets"
    end

    def description
      <<~INSTRUCTIONS
        Lists the dated savings targets on budget categories (sinking funds:
        car insurance, an annual tax, maintenance) as one budget month sees
        them: the target, when it is due, what the category already holds
        (its rollover), what this month needs to stay on schedule, and the
        status: funded, covered (this month's allocation covers it),
        underfunded or overdue.

        A target only accumulates when the category rolls over
        (`accumulates`).

        Parameters:
        - `month` (optional): "YYYY-MM" or "MMM-YYYY". Defaults to the current month.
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
    targets = budget.budget_categories.filter_map do |budget_category|
      progress = budget_category.target_progress
      next unless progress

      target = progress.target
      {
        category: budget_category.category.display_name,
        amount: amount(progress.amount, budget.currency),
        due_month: progress.due_date.strftime("%Y-%m"),
        repeat_every_months: target.repeat_every_months,
        months_remaining: progress.months_remaining,
        held: amount(progress.available, budget.currency),
        budgeted_this_month: amount(progress.budgeted, budget.currency),
        needed_this_month: amount(progress.needed, budget.currency),
        shortfall: amount(progress.shortfall, budget.currency),
        status: progress.status,
        accumulates: progress.accumulates?
      }
    end

    { month: budget.to_param, currency: budget.currency, targets: targets }
  rescue Assistant::Error => e
    error("invalid_params", e.message)
  end
end
