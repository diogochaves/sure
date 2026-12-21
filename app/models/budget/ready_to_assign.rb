# YNAB's "every real has a job", for the cash in a budget's checking accounts.
#
# Money already saved gets its job through goals, which earmark parts of
# accounts; the month's budget gives the rest of the cash to categories. What
# is left has no job yet:
#
#   ready to assign = cash in depository accounts
#                   - goal earmarks held on those accounts
#                   - what the current month's categories still hold
#                   - what later months' budgets have already assigned
#                   - what the credit cards owe for spending already counted
#
# The last line is YNAB's credit card payment category: a purchase on a card
# leaves its envelope at once, but the cash that will pay the bill is still in
# checking, so without it that cash would read as free.
#
# It is one pool, as in YNAB: every open month (the one containing today and
# any later one already budgeted) draws on the same cash, so the figure is the
# same whichever open month is viewed. A later month counts its allocations
# only; its rollover is this month's leftover, already in the envelopes above.
#
# Negative means the budget has promised more than the cash there is.
#
# `next_month` says whether the month after the current one is already paid
# for by cash in hand ("a month ahead"): covered when nothing is overassigned
# once its budget is counted; before it is budgeted, the current month's plan
# stands in for what it will need.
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

  monetize :cash, :earmarked_for_goals, :held_by_categories, :assigned_to_later_months, :card_payments, :amount, :to_invest

  NextMonth = Data.define(:start_date, :budgeted, :needed, :gap) do
    def covered? = gap.zero?
  end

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

  # The money still left in the current month's envelopes: allocation plus rollover
  # minus spending, per envelope, never below zero. An overspent envelope has
  # already spent its cash (the balance shows it), and letting its negative
  # remainder offset another envelope would read as money freed up.
  #
  # Envelopes, counted once each: a subcategory with its own allocation is
  # one; its parent's remaining pool (the parent's own reserve, shared with
  # the subcategories that inherit it) is another. Inheriting subcategories
  # have no envelope of their own.
  def held_by_categories
    @held_by_categories ||= current_budget ? envelopes_left(current_budget) : 0.to_d
  end

  def assigned_to_later_months
    @assigned_to_later_months ||= later_budgets.sum { |later| later.allocated_spending.to_d }
  end

  def card_payments
    budget.unpaid_card_spending
  end

  def amount
    cash - earmarked_for_goals - held_by_categories - assigned_to_later_months - card_payments
  end

  def overassigned?
    amount.negative?
  end

  # The month after the current one, and what cash in hand leaves it short.
  def next_month
    @next_month ||= begin
      following = later_budgets.first if later_budgets.first&.start_date == next_start_date
      if following
        NextMonth.new(start_date: following.start_date, budgeted: true, needed: following.allocated_spending.to_d,
                      gap: [ -amount, 0 ].max)
      else
        estimate = current_budget&.budgeted_spending.to_d
        NextMonth.new(start_date: next_start_date, budgeted: false, needed: estimate,
                      gap: [ estimate - [ amount, 0 ].max, 0 ].max)
      end
    end
  end

  private
    def envelopes_left(month_budget)
      month_budget.budget_categories.sum do |budget_category|
        next 0.to_d if budget_category.inherits_parent_budget?

        remaining = budget_category.subcategory? ? budget_category.available_to_spend : shared_pool_remaining(budget_category)
        [ remaining.to_d, 0 ].max
      end
    end

    # The budget of the period containing today, for the same owner.
    def current_budget
      return @current_budget if defined?(@current_budget)

      today = Date.current
      @current_budget = if budget.start_date <= today && budget.end_date >= today
        budget
      else
        sibling_budgets.find_by("start_date <= ? AND end_date >= ?", today, today)
      end
    end

    def later_budgets
      @later_budgets ||= sibling_budgets.where("start_date > ?", Date.current)
                                        .where.not(budgeted_spending: nil)
                                        .includes(:budget_categories)
                                        .order(:start_date).to_a
    end

    def next_start_date
      current_budget ? current_budget.end_date + 1 : Date.current.next_month.beginning_of_month
    end

    def sibling_budgets
      Budget.where(family_id: budget.family_id, user_id: budget.user_id)
    end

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
