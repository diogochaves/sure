# Shares an extra income transaction out to goals by the family's rule
# (Goal::ExtraDistribution): new previews the split, create records it as
# earmarks, destroy takes them back.
class Transactions::ExtraDistributionsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_entry
  before_action :require_edit_permission!

  def new
    @distribution = Goal::ExtraDistribution.new(@entry)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.transactions"), transactions_path ], [ t(".title"), nil ] ]
  end

  def create
    Goal::ExtraDistribution.new(@entry).apply!
    redirect_back_or_to transactions_path, notice: t(".success")
  rescue Goal::ExtraDistribution::Refused => e
    redirect_back_or_to transactions_path, alert: t("transactions.extra_distributions.refused.#{e.reason}")
  end

  def destroy
    Goal::ExtraDistribution.new(@entry).undo!
    redirect_back_or_to transactions_path, notice: t(".success")
  rescue Goal::ExtraDistribution::Refused => e
    redirect_back_or_to transactions_path, alert: t("transactions.extra_distributions.refused.#{e.reason}")
  end

  private
    def set_entry
      @entry = Current.accessible_entries.find(params[:transaction_id])
    end

    def require_edit_permission!
      return if @entry.account.permission_for(Current.user).in?([ :owner, :full_control ])

      redirect_back_or_to transactions_path, alert: t("transactions.extra_distributions.refused.not_allowed")
    end
end
