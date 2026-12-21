# Links a vehicle account to its FIPE table entry and refreshes its value
# from it (Vehicle::FipeValuation). The account id is the vehicle's id in the
# URL, like the other vehicle routes.
class Vehicles::FipeController < ApplicationController
  before_action :require_preview_features!
  before_action :set_account
  before_action :require_edit_permission!

  # Step 1 asks for the FIPE code; step 2 (with `fipe_code`) lists the model
  # years and fuels priced under it.
  def new
    @fipe_code = params[:fipe_code].to_s.strip.presence
    return unless @fipe_code

    response = Provider::BrasilApiFipe.new.prices(@fipe_code)
    if response.success?
      @prices = response.data
    else
      @error = response.error.message
    end
  end

  def create
    model_year, fuel_code = params.require(:fipe_option).split(":", 2)
    result = valuation.link!(fipe_code: params.require(:fipe_code), model_year: model_year, fuel_code: fuel_code)
    redirect_to account_path(@account), **flash_for(result, :linked)
  end

  def update
    redirect_to account_path(@account), **flash_for(valuation.refresh!(force: true), :refreshed)
  end

  def destroy
    valuation.unlink!
    redirect_to account_path(@account), notice: t(".success")
  end

  private
    def set_account
      @account = Current.user.accessible_accounts.where(accountable_type: "Vehicle").find(params[:vehicle_id])
    end

    def require_edit_permission!
      return if @account.permission_for(Current.user).in?([ :owner, :full_control ])

      redirect_to account_path(@account), alert: t("vehicles.fipe.not_allowed")
    end

    def valuation
      @valuation ||= Vehicle::FipeValuation.new(@account.vehicle)
    end

    def flash_for(result, success_key)
      return { notice: t("vehicles.fipe.#{success_key}") } if result.success?
      return { alert: t("vehicles.fipe.wrong_currency") } if result.status == :wrong_currency

      { alert: result.error&.message.presence || t("providers.brasil_api_fipe.errors.unavailable") }
    end
end
