# YNAB's "every real has a job", for the cash in a budget's checking accounts.
#
# Money already saved gets its job through goals, which earmark parts of
# accounts; the month's budget gives the rest of the cash to categories. What
# is left has no job yet:
#
#   ready to assign = cash in depository accounts
#                   - goal earmarks held on those accounts
#                   - what this month's categories still hold
#
# Negative means the budget has promised more than the cash there is.
#
# The goal earmarks on depository accounts that earn no interest are also
# reported on their own as "to invest": money saved for a goal that sits idle
# in checking rather than in an investment. An earmark on a yield-bearing
# account is still cash and still earmarked, so only this figure leaves it out.
#
# Cash and earmarks come from Budget (same account scope, conversion and
# missing-currency warning); everything is in the budget's currency.
class Budget::ReadyToAssign
  include Monetizable

  monetize :cash, :earmarked_for_goals, :held_by_categories, :amount, :to_invest

  attr_reader :budget

  delegate :currency, :missing_cash_currencies, to: :budget

  def initialize(budget)
    @budget = budget
  end

  def cash
    budget.available_cash
  end

  def earmarked_for_goals
    budget.earmarked_for_goals
  end

  def to_invest
    budget.idle_goal_earmarks
  end

  # The money still left in the month's envelopes: allocation plus rollover
  # minus spending, per envelope, never below zero. An overspent envelope has
  # already spent its cash (the balance shows it), and letting its negative
  # remainder offset another envelope would read as money freed up.
  #
  # Envelopes, counted once each: a subcategory with its own allocation is
  # one; its parent's remaining pool (the parent's own reserve, shared with
  # the subcategories that inherit it) is another. Inheriting subcategories
  # have no envelope of their own.
  def held_by_categories
    @held_by_categories ||= budget.budget_categories.sum do |budget_category|
      next 0.to_d if budget_category.inherits_parent_budget?

      remaining = budget_category.subcategory? ? budget_category.available_to_spend : shared_pool_remaining(budget_category)
      [ remaining.to_d, 0 ].max
    end
  end

  def amount
    cash - earmarked_for_goals - held_by_categories
  end

  def overassigned?
    amount.negative?
  end

  private
    # A parent's stored allocation already contains its ring-fenced
    # children's, and its spending theirs, so both come out; what remains is
    # the parent's own pool. This is BudgetCategory#available_to_spend for an
    # inheriting child, before its floor at zero.
    def shared_pool_remaining(parent)
      ring_fenced = parent.subcategories.reject(&:inherits_parent_budget?)

      budget = (parent[:budgeted_spending] || 0) + parent.rolled_over_amount -
               ring_fenced.sum { |child| child[:budgeted_spending] || 0 }
      spending = parent.actual_spending - ring_fenced.sum(&:actual_spending)

      budget - spending
    end
end
