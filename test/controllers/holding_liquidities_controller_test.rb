require "test_helper"

class HoldingLiquiditiesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:investment)
    @holding = holdings(:one)
    @term = HoldingTerm.create!(account: @account, security: @holding.security, currency: "USD",
                                maturity_date: Date.current + 1.year, locked_until: Date.current + 30.days,
                                net_redeemable_amount: 2100, rate_index: "CDI", rate_index_percent: 110, tax_exempt: true)
  end

  test "the holdings list shows each position's liquidity to preview users" do
    enable_preview(true)

    get holdings_url(account_id: @account.id)

    assert_response :success
    assert_select "#holdings_liquidity" do
      assert_select "td", text: I18n.l(@term.maturity_date)
      assert_select "span", text: "Locked until #{I18n.l(@term.locked_until)}"
      assert_select "td", text: /110% of CDI/
      assert_select "td", text: "$2,100.00"
      assert_select "td", text: "$2,150.00"
    end
  end

  test "the holdings list says when a position is redeemable today" do
    enable_preview(true)
    @term.update!(locked_until: Date.current - 1.day)

    get holdings_url(account_id: @account.id)

    assert_select "#holdings_liquidity span", text: "Redeemable today"
  end

  test "the holdings list shows what redeeming costs and when income tax drops" do
    enable_preview(true)
    @term.update!(tax_exempt: false, investment_type: "FIXED_INCOME", amount_profit: 200,
                  purchase_date: Date.current - 100.days)

    get holdings_url(account_id: @account.id)

    assert_select "#holdings_liquidity" do
      assert_select "td", text: "$50.00 (25% of the profit)"
      assert_select "td", text: /22.5%/
      assert_select "p", text: "Drops to 20% on #{I18n.l(Date.current + 81.days)}"
    end
  end

  test "the holdings list says a tax-exempt position is exempt" do
    enable_preview(true)
    @term.update!(investment_type: "FIXED_INCOME", purchase_date: Date.current - 10.days)

    get holdings_url(account_id: @account.id)

    assert_select "#holdings_liquidity td", text: /Exempt/
    assert_select "#holdings_liquidity p", text: /IOF/, count: 0
  end

  test "the holding drawer shows the IOF window and the market-price note" do
    enable_preview(true)
    @term.update!(tax_exempt: false, investment_type: "FIXED_INCOME", investment_subtype: "TREASURY",
                  purchase_date: Date.current - 10.days)

    get holding_url(@holding)

    assert_select "##{ActionView::RecordIdentifier.dom_id(@holding, :liquidity)}" do
      assert_select "dd", text: /22.5%/
      assert_select "span", text: "IOF 66% until #{I18n.l(Date.current + 20.days)}"
      assert_select "dd", text: "$50.00"
      assert_select "div", text: I18n.t("holding_terms.redemption.marked_to_market")
    end
  end

  test "the holdings list hides liquidity without preview access" do
    enable_preview(false)

    get holdings_url(account_id: @account.id)

    assert_response :success
    assert_select "#holdings_liquidity", count: 0
  end

  test "the holding drawer shows the terms and the override to preview users" do
    enable_preview(true)

    get holding_url(@holding)

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(@holding, :liquidity)}" do
      assert_select "dd", text: "Yes"
      assert_select "select[name='holding_term[liquidity_override]'] option[value='at_maturity']"
    end
  end

  test "the holding drawer hides liquidity without preview access" do
    enable_preview(false)

    get holding_url(@holding)

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(@holding, :liquidity)}", count: 0
  end

  test "sets and clears the liquidity override" do
    enable_preview(true)

    patch holding_liquidity_url(@holding), params: { holding_term: { liquidity_override: "daily" } }

    assert_redirected_to account_path(@account, tab: "holdings")
    assert_equal "daily", @term.reload.liquidity_override
    assert @term.redeemable_today?

    patch holding_liquidity_url(@holding), params: { holding_term: { liquidity_override: "" } }

    assert_nil @term.reload.liquidity_override
  end

  test "refuses an unknown override" do
    enable_preview(true)

    patch holding_liquidity_url(@holding), params: { holding_term: { liquidity_override: "weekly" } }

    assert_equal "Could not save the liquidity for this holding.", flash[:alert]
    assert_nil @term.reload.liquidity_override
  end

  test "redirects users without preview access" do
    enable_preview(false)

    patch holding_liquidity_url(@holding), params: { holding_term: { liquidity_override: "daily" } }

    assert_redirected_to root_path
    assert_nil @term.reload.liquidity_override
  end

  test "a reader without write access cannot set the override" do
    sign_in users(:family_member)
    users(:family_member).update!(preferences: (users(:family_member).preferences || {}).merge("preview_features_enabled" => true))
    AccountShare.create!(account: @account, user: users(:family_member), permission: "read_only", include_in_finances: true)

    patch holding_liquidity_url(@holding), params: { holding_term: { liquidity_override: "daily" } }

    assert_nil @term.reload.liquidity_override
  end

  private
    def enable_preview(enabled)
      @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => enabled))
    end
end
