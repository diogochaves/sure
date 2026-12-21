# Card installments still to come (UpcomingInstallments), with what discount
# would make paying each purchase early worth it.
class InstallmentsController < ApplicationController
  before_action :require_preview_features!

  def index
    @monthly_yield_percent = monthly_yield_percent
    @installments = UpcomingInstallments.new(
      accounts: Current.user.accessible_accounts,
      currency: Current.family.primary_currency_code,
      monthly_yield: @monthly_yield_percent / 100
    )
    @breadcrumbs = plan_breadcrumb_prefix + [ [ t(".title"), nil ] ]
  end

  private
    def monthly_yield_percent
      value = params[:monthly_yield].presence&.tr(",", ".")&.to_d
      value&.between?(0, 10) ? value : UpcomingInstallments::DEFAULT_MONTHLY_YIELD * 100
    end
end
