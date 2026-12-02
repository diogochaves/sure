# The user's liquidity override on a position whose terms a provider reports,
# for when the derived liquidity is wrong (a CDB the bank only redeems at
# maturity but reports no lock-up for). A sync never clears it.
class HoldingLiquiditiesController < ApplicationController
  before_action :require_preview_features!
  before_action :set_holding
  before_action :require_holding_write_permission!

  def update
    term = @holding.holding_term
    override = params.dig(:holding_term, :liquidity_override).presence

    if term&.update(liquidity_override: override)
      flash[:notice] = t(".success")
    else
      flash[:alert] = t(".error")
    end

    redirect_to account_path(@holding.account, tab: "holdings")
  end

  private
    def set_holding
      @holding = Current.family.holdings
                   .joins(:account)
                   .merge(Account.accessible_by(Current.user))
                   .find(params[:holding_id])
    end

    def require_holding_write_permission!
      require_account_permission!(@holding.account)
    end
end
