# A budget category's savings target. The target belongs to the category, so
# it reaches every budget month; the month in the URL is only where the user
# set it from and where the page returns to.
class BudgetCategories::TargetsController < ApplicationController
  include BudgetOwnership

  before_action :require_preview_features!
  before_action :set_budget
  before_action :ensure_budget_editable!
  before_action :set_budget_category
  before_action :redirect_to_existing_target, only: %i[new create]

  # Not `build_target`: on a has_one that already has a record, building a
  # replacement destroys the current one straight away.
  def new
    @target = CategoryTarget.new(
      category: @budget_category.category,
      currency: @budget.currency,
      target_date: @budget.start_date.next_year
    )
  end

  def create
    @target = CategoryTarget.new(target_params.merge(category: @budget_category.category, currency: @budget.currency))

    if @target.save
      redirect_after_change notice: t(".success")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    @target = find_target
  end

  def update
    @target = find_target

    if @target.update(target_params)
      redirect_after_change notice: t(".success")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    find_target.destroy!
    redirect_after_change notice: t(".success")
  end

  # Sets this month's allocation to what the target needs, through the same
  # path a typed amount takes, so parents, siblings and the rollover chain
  # stay in step.
  def fund
    progress = @budget_category.target_progress
    raise ActiveRecord::RecordNotFound unless progress

    if progress.shortfall.positive?
      @budget_category.update_budgeted_spending!(progress.needed.amount)
      Budget::RolloverCalculator.new(family: @budget.family, user: @budget.user).recompute!
    end

    @budget.reload
    @budget_category = @budget.budget_categories.find(@budget_category.id)

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_back_or_to budget_path(@budget, **budget_owner_query), notice: t(".success") }
    end
  end

  private
    def set_budget
      start_date = Budget.param_to_date(params[:budget_month_year], family: Current.family)
      @budget = resolve_budget(start_date)
      raise ActiveRecord::RecordNotFound unless @budget
    end

    # Uncategorized is synthesized on read and has no row, so it can never
    # be found here.
    def set_budget_category
      @budget_category = @budget.budget_categories.find(params[:budget_category_id])
    end

    def redirect_to_existing_target
      return unless @budget_category.category.target

      redirect_to edit_budget_budget_category_target_path(@budget, @budget_category, **budget_owner_query)
    end

    def find_target
      @budget_category.category.target || raise(ActiveRecord::RecordNotFound)
    end

    def target_params
      params.require(:category_target).permit(:amount, :target_date, :repeat_every_months)
    end

    # The dialog is opened from the budget editor or the category drawer;
    # either way the page behind it holds the figures that just changed.
    def redirect_after_change(notice:)
      url = url_from(request.referer) || budget_budget_categories_path(@budget, **budget_owner_query)
      flash[:notice] = notice

      respond_to do |format|
        format.html { redirect_to url }
        format.turbo_stream { render turbo_stream: turbo_stream.action(:redirect, url) }
      end
    end
end
