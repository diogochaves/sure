require "test_helper"

# The review queue (Entry::Reviewable) as the web shows and changes it.
class TransactionsReviewTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper
  include ActionView::RecordIdentifier

  setup do
    sign_in @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @entry = entries(:transaction)
    @entry.update_columns(reviewed_at: nil)
  end

  test "index shows the queue count and a review button per row" do
    get transactions_url

    assert_response :success
    assert_select "#review_queue_link", text: /a revisar|to review/
    assert_select "##{dom_id(@entry, :review)} form[action=?]", review_transaction_path(@entry.transaction, reviewed: true)
  end

  test "index hides the queue and the buttons without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get transactions_url

    assert_response :success
    assert_select "#review_queue_link", count: 0
    assert_select "##{dom_id(@entry, :review)} form", count: 0
  end

  test "future-dated rows leave the list for the folded scheduled block" do
    future = create_transaction(name: "Parcela futura 2/3", date: 1.month.from_now.to_date)

    get transactions_url

    assert_select "details", text: /agendada|scheduled transaction/i do
      assert_select "##{dom_id(future)}"
    end
    assert_select "##{dom_id(future)}", count: 1
  end

  test "an explicit end date brings future rows back into the list" do
    future = create_transaction(name: "Parcela futura 2/3", date: 1.month.from_now.to_date)

    get transactions_url(q: { end_date: 2.months.from_now.to_date.to_s })

    assert_select "details", text: /agendada|scheduled transaction/i, count: 0
    assert_select "##{dom_id(future)}", count: 1
  end

  test "the awaiting filter lists only the queue" do
    reviewed = create_transaction(name: "Já revisada")
    reviewed.mark_reviewed!

    get transactions_url(q: { review_status: [ "awaiting" ] })

    assert_select "##{dom_id(@entry)}", count: 1
    assert_select "##{dom_id(reviewed)}", count: 0
  end

  test "review toggles the mark" do
    patch review_transaction_url(@entry.transaction, reviewed: true)
    assert @entry.reload.reviewed?

    patch review_transaction_url(@entry.transaction, reviewed: false), as: :turbo_stream
    assert_not @entry.reload.reviewed?
    assert_match dom_id(@entry, :review), response.body
  end

  test "reviewing redraws the transactions nav dot in place" do
    Entry.where.not(id: @entry.id).update_all(reviewed_at: Time.current)

    get transactions_url
    assert_select "[data-nav-attention='transactions'] [role='img']"

    patch review_transaction_url(@entry.transaction, reviewed: true), as: :turbo_stream

    stream = response.body[%r{<turbo-stream[^>]*nav-attention[^>]*>.*?</turbo-stream>}m]
    assert stream, "expected a stream redrawing the nav dot"
    assert_no_match(/role="img"/, stream)
  end

  test "creating a transaction by hand marks it reviewed" do
    assert_difference "Entry.count" do
      post transactions_url, params: {
        entry: {
          account_id: accounts(:depository).id, name: "À mão", date: Date.current, currency: "USD",
          amount: 10, nature: "outflow", entryable_type: "Transaction", entryable_attributes: { category_id: categories(:food_and_drink).id }
        }
      }
    end

    assert Entry.order(:created_at).last.reviewed?
  end

  test "editing a transaction marks it reviewed" do
    patch transaction_url(@entry), params: { entry: { notes: "visto" } }

    assert @entry.reload.reviewed?
  end

  test "changing the category from the list marks it reviewed" do
    patch transaction_category_url(@entry), params: {
      entry: { entryable_type: "Transaction", entryable_attributes: { id: @entry.transaction.id, category_id: categories(:food_and_drink).id } }
    }, as: :turbo_stream

    assert @entry.reload.reviewed?
  end

  test "bulk mark as reviewed" do
    other = create_transaction(name: "Outra")

    post transactions_bulk_update_url, params: { bulk_update: { reviewed: "true", entry_ids: [ @entry.id, other.id ] } }

    assert_redirected_to transactions_url
    assert @entry.reload.reviewed?
    assert other.reload.reviewed?
  end

  test "bulk mark leaves read-only shares alone" do
    shared = accounts(:depository)
    shared.update_columns(owner_id: users(:family_member).id)
    AccountShare.where(account: shared).delete_all
    AccountShare.create!(account: shared, user: @user, permission: "read_only")

    post transactions_bulk_update_url, params: { bulk_update: { reviewed: "true", entry_ids: [ @entry.id ] } }

    assert_not @entry.reload.reviewed?
  end

  test "a row waiting for review says who set its category" do
    @entry.transaction.enrich_attribute(:category_id, categories(:one).id, source: "agent")

    get transactions_url

    assert_select "##{dom_id(@entry, :category_origin)} [aria-label=?]", I18n.t("transactions.category_origin.agent")

    @entry.mark_reviewed!
    get transactions_url

    assert_select "##{dom_id(@entry, :category_origin)} [aria-label]", count: 0
  end

  test "the drawer names the rule that set the category" do
    rule = @user.family.rules.create!(name: "Cafés", resource_type: "transaction",
      actions: [ Rule::Action.new(action_type: "set_transaction_category", value: categories(:one).id) ])
    @entry.transaction.enrich_attribute(:category_id, categories(:one).id, source: "rule", metadata: { "rule_id" => rule.id })

    get transaction_url(@entry)

    assert_select "[data-testid=category-origin]", text: /Cafés/
  end

  test "categorize with AI sends only the queue's uncategorized rows" do
    Ai.stubs(:availability).returns(Ai::Availability.available(:categorize))
    @entry.transaction.update_columns(category_id: nil)
    reviewed = create_transaction(name: "Revisada")
    reviewed.mark_reviewed!
    categorized = create_transaction(name: "Com categoria", category: categories(:food_and_drink))

    Family.any_instance.expects(:auto_categorize_transactions_later).with do |scope|
      ids = scope.pluck(:id)
      ids.include?(@entry.transaction.id) && !ids.include?(reviewed.transaction.id) && !ids.include?(categorized.transaction.id)
    end

    post transactions_review_categorization_url

    assert_redirected_to transactions_url
    assert_not @entry.reload.reviewed?
  end

  test "categorize with AI explains why when AI is not available" do
    Ai.stubs(:availability).returns(Ai::Availability.unavailable(:categorize, :no_family_consent))
    Family.any_instance.expects(:auto_categorize_transactions_later).never

    post transactions_review_categorization_url

    assert_redirected_to transactions_url
    assert flash[:alert].present?
  end

  test "the queue shows the AI button only when AI can run" do
    @entry.transaction.update_columns(category_id: nil)

    get transactions_url
    assert_select "form[action=?]", transactions_review_categorization_path, count: 0

    Ai.stubs(:availability).returns(Ai::Availability.available(:categorize))
    get transactions_url
    assert_select "form[action=?]", transactions_review_categorization_path
  end

  test "the AI buttons come in the order they're used and show a run in progress" do
    Ai.stubs(:availability).returns(Ai::Availability.available(:categorize))
    @entry.transaction.update_columns(category_id: nil)
    @entry.transaction.update_columns(locked_attributes: { "category_id" => Time.current.iso8601 })
    other = create_transaction(name: "Escolhida à mão", category: categories(:food_and_drink))
    other.transaction.lock_attr!(:category_id)

    get transactions_url
    header = css_select("header").first.to_html
    assert_operator header.index("review_queue_link"), :<, header.index(transactions_review_categorization_path)
    assert_operator header.index(transactions_review_categorization_path), :<, header.index(transactions_category_learnings_path)

    Ai::GenerationRun.create!(family: @user.family, feature: "categorize", item_count: 1)
    get transactions_url
    assert_select "form[action=?]", transactions_review_categorization_path, count: 0
    assert_match I18n.t("transactions.index.categorizing_with_ai"), response.body
  end

  test "rows the AI left blank leave the button for a quiet note with a retry" do
    Entry.where.not(id: @entry.id).update_all(reviewed_at: Time.current)
    Ai.stubs(:availability).returns(Ai::Availability.available(:categorize))
    @entry.transaction.update_columns(category_id: nil, ai_category_declined_at: Time.current)

    get transactions_url

    assert_select "form[action=?]", transactions_review_categorization_path, count: 0
    assert_includes response.body, ERB::Util.html_escape(I18n.t("transactions.index.ai_declined", count: 1))
    assert_select "form[action=?]", transactions_review_categorization_path(retry: 1)
  end

  test "categorize with AI skips what it already left blank unless asked to retry" do
    Entry.where.not(id: @entry.id).update_all(reviewed_at: Time.current)
    Ai.stubs(:availability).returns(Ai::Availability.available(:categorize))
    @entry.transaction.update_columns(category_id: nil, ai_category_declined_at: Time.current)
    Family.any_instance.expects(:auto_categorize_transactions_later).never

    post transactions_review_categorization_url

    Family.any_instance.unstub(:auto_categorize_transactions_later)
    Family.any_instance.expects(:auto_categorize_transactions_later).with { |scope| scope.pluck(:id) == [ @entry.transaction.id ] }
    post transactions_review_categorization_url(retry: 1)
  end
end
