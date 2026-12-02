require "test_helper"

class InstallmentsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    create_transaction(account: accounts(:credit_card), name: "Laptop 2/3", amount: 300, currency: "USD",
                       date: Date.current.next_month.change(day: 15))
  end

  test "redirects users without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get installments_path

    assert_redirected_to root_path
  end

  test "lists the purchases" do
    get installments_path

    assert_response :success
    assert_match "Laptop", response.body
  end

  test "takes the yield from the query and ignores nonsense" do
    get installments_path(monthly_yield: "0,8")
    assert_select "input[name=monthly_yield][value=?]", "0.8"

    get installments_path(monthly_yield: "50")
    assert_select "input[name=monthly_yield][value=?]", "1"
  end

  test "the plan hub shows the card" do
    get plan_path

    assert_select "a[href=?]", installments_path
  end
end
