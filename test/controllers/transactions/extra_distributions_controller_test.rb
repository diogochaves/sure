require "test_helper"

class Transactions::ExtraDistributionsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @account = accounts(:depository)
    @goal = goals(:emergency_fund)
    @goal.update!(extra_share_percent: 50)
    @entry = create_transaction(account: @account, amount: -1_000, currency: "USD", name: "Bonus")
  end

  test "redirects users without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get new_transaction_extra_distribution_path(@entry)

    assert_redirected_to root_path
  end

  test "new previews the split" do
    get new_transaction_extra_distribution_path(@entry)

    assert_response :success
    assert_match @goal.name, response.body
  end

  test "create earmarks the goal's share and stamps the income" do
    before = @goal.goal_accounts.find_by!(account: @account).allocated_amount

    post transaction_extra_distribution_path(@entry)

    assert_redirected_to transactions_path
    assert_equal before + 500, @goal.goal_accounts.find_by!(account: @account).allocated_amount
    assert Goal::ExtraDistribution.stamp_for(@entry.reload)
  end

  test "create twice is refused" do
    post transaction_extra_distribution_path(@entry)
    post transaction_extra_distribution_path(@entry)

    assert_equal I18n.t("transactions.extra_distributions.refused.already_distributed"), flash[:alert]
  end

  test "destroy undoes it" do
    before = @goal.goal_accounts.find_by!(account: @account).allocated_amount
    post transaction_extra_distribution_path(@entry)

    delete transaction_extra_distribution_path(@entry)

    assert_equal before, @goal.goal_accounts.find_by!(account: @account).allocated_amount
    assert_nil Goal::ExtraDistribution.stamp_for(@entry.reload)
  end

  test "the drawer offers it on income in a cash account" do
    get transaction_path(@entry)

    assert_select "a[href=?]", new_transaction_extra_distribution_path(@entry)
  end

  test "the drawer does not offer it on an outflow" do
    outflow = create_transaction(account: @account, amount: 50, currency: "USD")

    get transaction_path(outflow)

    assert_select "a[href=?]", new_transaction_extra_distribution_path(outflow), count: 0
  end
end
