# Gives part of what is ready to assign to a goal: YNAB's "assign to a
# savings target", for money left over once the month's categories have
# theirs. The goal earmarks the amount on a cash account; no money moves, and
# ready to assign drops by the same amount.
class Budget::GoalAssignment
  Refused = Class.new(StandardError) do
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super(reason.to_s)
    end
  end

  attr_reader :budget, :goal, :account, :amount

  def initialize(budget:, goal:, account:, amount:)
    @budget = budget
    @goal = goal
    @account = account
    @amount = amount.to_d
  end

  # Cash accounts in the budget's currency: the amount is read off ready to
  # assign, which is in that currency.
  def self.accounts_for(budget)
    budget.cash_accounts.where(currency: budget.currency).order(:name)
  end

  def apply!
    raise Refused.new(:past_month) unless budget.current_or_future?
    raise Refused.new(:not_cash) unless self.class.accounts_for(budget).exists?(account.id)
    raise Refused.new(:non_positive) unless amount.positive?
    raise Refused.new(:more_than_ready) if amount > budget.ready_to_assign.amount.round(2)

    goal.add_earmark!(account, amount)
    self
  rescue Goal::EarmarkRefused => e
    raise Refused.new(e.reason)
  end
end
