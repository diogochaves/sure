require "test_helper"

class Vehicles::FipeControllerTest < ActionDispatch::IntegrationTest
  include FipeTestHelper

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @account = brl_vehicle_account
  end

  test "redirects users without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get new_vehicle_fipe_path(@account)

    assert_redirected_to root_path
  end

  test "new asks for the code, then lists the years priced under it" do
    get new_vehicle_fipe_path(@account)
    assert_select "input[name=fipe_code]"

    stub_fipe
    get new_vehicle_fipe_path(@account, fipe_code: FIPE_CODE)
    assert_select "input[type=radio][name=fipe_option]", count: 2
  end

  test "create links and update refreshes" do
    stub_fipe

    post vehicle_fipe_path(@account), params: { fipe_code: FIPE_CODE, fipe_option: "2023:G" }
    assert_redirected_to account_path(@account)
    assert_equal FIPE_CODE, @account.vehicle.reload.fipe_code

    patch vehicle_fipe_path(@account)
    assert_equal I18n.t("vehicles.fipe.refreshed"), flash[:notice]

    delete vehicle_fipe_path(@account)
    assert_nil @account.vehicle.reload.fipe_code
  end

  test "the account page shows the panel" do
    get account_path(@account)

    assert_select "a[href=?]", new_vehicle_fipe_path(@account)
  end

  test "the account menu offers the link from any tab" do
    get account_path(@account, tab: "activity")

    assert_select "[data-testid=account-menu] a[href=?]", new_vehicle_fipe_path(@account)
  end

end
