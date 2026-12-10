require "test_helper"

class Transactions::CategoryLearningsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @family = @user.family
  end

  test "create starts an analysis and shows it" do
    Ai.stubs(:availability).returns(Ai::Availability.available(:learn_categories))
    started = @family.category_learnings.create!(user: @user, status: :pending, corrections_until: Time.current)
    CategoryLearning.stubs(:unfinished_for).returns(nil)
    CategoryLearning.expects(:start!).returns(started)

    post transactions_category_learnings_url

    assert_redirected_to transactions_category_learning_url(started)
  end

  test "create explains why when AI is not available" do
    Ai.stubs(:availability).returns(Ai::Availability.unavailable(:learn_categories, :user_disabled))
    CategoryLearning.expects(:start!).never

    post transactions_category_learnings_url

    assert flash[:alert].present?
  end

  test "show lists the proposals with apply and dismiss" do
    get transactions_category_learning_url(learning)

    assert_response :success
    assert_select "form[action=?]", apply_transactions_category_learning_path(learning, index: 0)
    assert_select "form[action=?]", dismiss_transactions_category_learning_path(learning, index: 0)
  end

  test "apply and dismiss decide a proposal" do
    post apply_transactions_category_learning_url(learning, index: 0)
    assert_equal "applied", learning.reload.proposals.first["state"]
    assert_match "Padaria", @family.reload.ai_family_instructions
  end

  test "needs preview" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get transactions_category_learning_url(learning)

    assert_redirected_to root_path
  end

  test "create reopens an analysis with open proposals instead of paying again" do
    Ai.stubs(:availability).returns(Ai::Availability.available(:learn_categories))
    CategoryLearning.expects(:start!).never
    learning

    post transactions_category_learnings_url

    assert_redirected_to transactions_category_learning_url(learning)
  end

  test "transactions offers to continue an analysis with open proposals" do
    Ai.stubs(:availability).returns(Ai::Availability.available(:learn_categories))
    learning

    get transactions_url

    assert_select "a[href=?]", transactions_category_learning_path(learning), text: /#{Regexp.escape(I18n.t("transactions.index.learning_open", count: 1))}/
  end

  private
    def learning
      @learning ||= @family.category_learnings.create!(
        user: @user, status: :complete, corrections_until: Time.current, corrections_count: 1,
        proposals: [ { "kind" => "instruction", "instruction" => "Padaria é alimentação.", "reason" => "x", "state" => "open" } ]
      )
    end
end
