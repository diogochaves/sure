# Budgets, in one go, what every underfunded category target needs this
# month (YNAB's "underfunded" quick budget). The per-row button does the same
# for one category.
class BudgetCategories::TargetFundingsController < ApplicationController
  include BudgetOwnership

  before_action :require_preview_features!
  before_action :set_budget
  before_action :ensure_budget_editable!

  def create
    funded = @budget.fund_category_targets!
    notice = funded.any? ? t(".success", count: funded.size) : t(".nothing")
    redirect_back_or_to budget_budget_categories_path(@budget, **budget_owner_query), notice: notice
  end

  private
    def set_budget
      start_date = Budget.param_to_date(params[:budget_month_year], family: Current.family)
      @budget = resolve_budget(start_date)
      raise ActiveRecord::RecordNotFound unless @budget
    end
end
