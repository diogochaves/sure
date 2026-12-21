# One budget month's view of a CategoryTarget.
#
# What the category already holds is the rollover it carried in from earlier
# months -- this month's own allocation is what the user is deciding, and
# spending inside the month does not count against the target. The shortfall
# is spread evenly over the months left until the due date, this one
# included, so a target due this month asks for all of it now.
class CategoryTarget::Progress
  attr_reader :target, :budget_category, :amount

  def initialize(target, budget_category)
    @target = target
    @budget_category = budget_category
    @amount = target.amount_money.exchange_to(currency)
  end

  def due_date
    @due_date ||= target.due_date_for(budget_category.budget.start_date)
  end

  # Months left to fund the target, counting this one. Zero or less once a
  # one-off target's month has passed.
  def months_remaining
    CategoryTarget.months_between(budget_category.budget.start_date, due_date) + 1
  end

  def available
    Money.new(budget_category.display_rolled_over_amount, currency)
  end

  def budgeted
    Money.new(budget_category.display_budgeted_spending, currency)
  end

  def needed
    return Money.new(0, currency) if funded?

    remaining = amount - available
    return remaining if months_remaining <= 1

    precision = Money::Currency.new(currency).default_precision
    Money.new((remaining.amount / months_remaining).ceil(precision), currency)
  end

  # How much more this month's allocation needs to reach `needed`.
  def shortfall
    gap = needed - budgeted
    gap.positive? ? gap : Money.new(0, currency)
  end

  def status
    if funded?
      :funded
    elsif overdue?
      :overdue
    elsif shortfall.positive?
      :underfunded
    else
      :covered
    end
  end

  def funded?
    available >= amount
  end

  def overdue?
    months_remaining < 1
  end

  # Without rollover, what this month sets aside does not reach the next one,
  # so the target never accumulates.
  def accumulates?
    source = budget_category.inherits_parent_budget? ? budget_category.parent_budget_category : budget_category
    source.present? && source.rollover_enabled?
  end

  private
    def currency
      budget_category.budget.currency
    end
end
