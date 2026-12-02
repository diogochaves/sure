require "test_helper"

class Goals::DistributionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    @emergency = goals(:emergency_fund)
    @vacation = goals(:vacation_italy)
  end

  test "redirects users without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get edit_goals_distribution_path

    assert_redirected_to root_path
  end

  test "edit lists the active goals" do
    get edit_goals_distribution_path

    assert_response :success
    assert_select "input[name=?]", "goals[#{@emergency.id}][extra_share_percent]"
    assert_select "input[name=?]", "goals[#{goals(:car_paydown).id}][extra_share_percent]", count: 0
  end

  test "update saves refill positions and percentages and clears blanks" do
    @vacation.update!(extra_share_percent: 30)

    patch goals_distribution_path, params: { goals: {
      @emergency.id => { extra_refill_position: "1", extra_share_percent: "" },
      @vacation.id => { extra_refill_position: "", extra_share_percent: "42.5" }
    } }

    assert_redirected_to goals_path
    assert_equal 1, @emergency.reload.extra_refill_position
    assert_nil @emergency.extra_share_percent
    assert_nil @vacation.reload.extra_refill_position
    assert_equal 42.5, @vacation.extra_share_percent
  end

  test "update refuses percentages over 100 and saves nothing" do
    patch goals_distribution_path, params: { goals: {
      @emergency.id => { extra_share_percent: "60" },
      @vacation.id => { extra_share_percent: "50" }
    } }

    assert_response :unprocessable_entity
    assert_nil @emergency.reload.extra_share_percent
    assert_nil @vacation.reload.extra_share_percent
  end

  test "goals of another family are ignored" do
    theirs = Account.create!(family: families(:empty), accountable: Depository.new, name: "Theirs", currency: "USD", balance: 100)
    other = families(:empty).goals.create!(name: "Theirs", target_amount: 100, currency: "USD") do |g|
      g.goal_accounts.build(account: theirs, allocated_amount: 50)
    end

    patch goals_distribution_path, params: { goals: { other.id => { extra_share_percent: "10" } } }

    assert_nil other.reload.extra_share_percent
  end
end
