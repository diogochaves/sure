# Gives part of a budget's ready to assign to a goal (Budget::GoalAssignment).
class Budgets::GoalAssignmentsController < ApplicationController
  include BudgetOwnership

  before_action :require_preview_features!
  before_action :set_budget
  before_action :ensure_budget_editable!

  def new
    @goals = Current.family.goals.where(state: "active").alphabetically
    @accounts = Budget::GoalAssignment.accounts_for(@budget)
    @amount = [ @budget.ready_to_assign.amount.round(2), 0 ].max
  end

  def create
    goal = Current.family.goals.where(state: "active").find(params.require(:goal_id))
    account = Budget::GoalAssignment.accounts_for(@budget).find(params.require(:account_id))
    Budget::GoalAssignment.new(budget: @budget, goal: goal, account: account, amount: params.require(:amount)).apply!

    redirect_to budget_path(@budget, **budget_owner_query), notice: t(".success", goal: goal.name)
  rescue Budget::GoalAssignment::Refused => e
    redirect_to budget_path(@budget, **budget_owner_query), alert: t("budgets.goal_assignments.refused.#{e.reason}")
  end

  private
    def set_budget
      start_date = Budget.param_to_date(params[:budget_month_year], family: Current.family)
      @budget = resolve_budget(start_date)
      raise ActiveRecord::RecordNotFound unless @budget
    end
end
