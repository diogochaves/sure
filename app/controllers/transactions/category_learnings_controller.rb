# "Learn from my corrections": starts an analysis of the categories chosen by
# hand and lets an admin apply or dismiss each proposal (CategoryLearning).
class Transactions::CategoryLearningsController < ApplicationController
  include AiFeatureGuard

  before_action :require_preview_features!
  before_action :require_admin!
  requires_ai :learn_categories, only: :create
  before_action :set_learning, only: %i[show apply dismiss]

  def show
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.transactions"), transactions_path ], [ t(".title"), nil ] ]
  end

  def create
    pending = Current.family.category_learnings.pending.order(:created_at).last
    if pending
      redirect_to transactions_category_learning_path(pending)
      return
    end

    learning = CategoryLearning.start!(family: Current.family, user: Current.user)
    redirect_to transactions_category_learning_path(learning)
  end

  def apply
    @learning.apply_proposal!(params.require(:index))
    redirect_to transactions_category_learning_path(@learning), notice: t(".applied")
  rescue CategoryLearning::Error, ActiveRecord::RecordInvalid, IndexError, ArgumentError => e
    redirect_to transactions_category_learning_path(@learning), alert: t(".failed", error: e.message)
  end

  def dismiss
    @learning.dismiss_proposal!(params.require(:index))
    redirect_to transactions_category_learning_path(@learning)
  rescue CategoryLearning::Error, IndexError, ArgumentError => e
    redirect_to transactions_category_learning_path(@learning), alert: t("transactions.category_learnings.apply.failed", error: e.message)
  end

  private
    def set_learning
      @learning = Current.family.category_learnings.find(params[:id])
    end
end
