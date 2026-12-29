# frozen_string_literal: true

require "test_helper"

# The routes and flows every provider on the kit shares are covered by
# PluggyItemsProviderKitTest; these are Pluggy's own.
class PluggyItemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
    SyncJob.stubs(:perform_later)
    @family = families(:dylan_family)
    @item = pluggy_items(:one)
  end

  test "a new connection is checked with Pluggy, saved for its owner and synced" do
    stub_upstream_item(clientUserId: "pluggy_#{@family.id}")

    assert_difference [ "PluggyItem.count", "Sync.count" ], 1 do
      post pluggy_items_url, params: { pluggy_item: new_item_params }
    end

    item = @family.pluggy_items.find_by!(pluggy_item_id: "item-itau")
    # The accounts page opens on the new connection, where its setup shows up.
    assert_redirected_to accounts_path(anchor: ActionView::RecordIdentifier.dom_id(item))
    assert_equal users(:family_admin), item.owner
    assert_equal %w[client secret], [ item.client_id, item.client_secret ]
  end

  test "a connection without a name gets the default one" do
    stub_upstream_item(connector: { id: PluggyItem::MEU_PLUGGY_CONNECTOR_ID })

    post pluggy_items_url, params: { pluggy_item: new_item_params(name: "") }

    assert_equal "Pluggy connection", @family.pluggy_items.find_by!(pluggy_item_id: "item-itau").name
  end

  test "a connection that fails the check is not saved, and the form keeps all but the secret" do
    stub_upstream_item(clientUserId: "pluggy_someone-else")

    assert_no_difference "PluggyItem.count" do
      post pluggy_items_url, params: { pluggy_item: new_item_params }, as: :turbo_stream
    end

    assert_response :unprocessable_entity
    assert_select "turbo-stream[action=replace][target=pluggy-providers-panel]"
    assert_includes response.body, I18n.t("pluggy_items.errors.item_not_owned")
    assert_includes response.body, %(value="item-itau")
    assert_includes response.body, %(value="client")
    assert_not_includes response.body, %(value="secret")
  end

  test "a rename keeps the stored credentials and does not ask Pluggy" do
    Provider::Pluggy.any_instance.expects(:get_item).never

    patch pluggy_item_url(@item), params: { pluggy_item: { name: "Nubank PF", client_id: "", client_secret: "" } }, as: :turbo_stream

    assert_response :success
    assert_equal [ "Nubank PF", "test_client", "test_secret" ], @item.reload.values_at(:name, :client_id, :client_secret)
  end

  test "a new secret or Item ID is checked with Pluggy before it is saved, then synced" do
    stub_upstream_item(clientUserId: "pluggy_someone-else")
    assert_no_difference "Sync.count" do
      patch pluggy_item_url(@item), params: { pluggy_item: { pluggy_item_id: "item-new" } }, as: :turbo_stream
    end
    assert_includes response.body, I18n.t("pluggy_items.errors.item_not_owned")
    assert_equal "item-1", @item.reload.pluggy_item_id

    stub_upstream_item(clientUserId: "pluggy_#{@family.id}")
    assert_difference "Sync.count", 1 do
      patch pluggy_item_url(@item), params: { pluggy_item: { client_secret: "new_secret" } }, as: :turbo_stream
    end
    assert_equal %w[test_client new_secret item-1], @item.reload.values_at(:client_id, :client_secret, :pluggy_item_id)
  end

  test "the Item ID cannot change while the connection is syncing" do
    @item.syncs.create!(status: "syncing")
    Provider::Pluggy.any_instance.expects(:get_item).never

    patch pluggy_item_url(@item), params: { pluggy_item: { pluggy_item_id: "item-new" } }, as: :turbo_stream

    assert_includes response.body, I18n.t("pluggy_items.errors.item_syncing")
    assert_equal "item-1", @item.reload.pluggy_item_id
  end

  test "a sync that starts while Pluggy answers keeps the Item ID it is reading" do
    Provider::Pluggy.any_instance.stubs(:get_item).with { @item.syncs.create!(status: "syncing") }.returns({ clientUserId: "pluggy_#{@family.id}" }.with_indifferent_access)

    patch pluggy_item_url(@item), params: { pluggy_item: { pluggy_item_id: "item-new" } }, as: :turbo_stream

    assert_includes response.body, I18n.t("pluggy_items.errors.item_syncing")
    assert_equal "item-1", @item.reload.pluggy_item_id
  end

  test "an Item ID another request connected after the check is refused when saving" do
    PluggyItem.any_instance.stubs(:upstream_item_problem).returns(nil)
    other = @family.pluggy_items.create!(name: "Itaú", client_id: "c", client_secret: "s", pluggy_item_id: "item-itau")

    assert_no_difference [ "PluggyItem.count", "Sync.count" ] do
      post pluggy_items_url, params: { pluggy_item: new_item_params(pluggy_item_id: "item-1") }, as: :turbo_stream
      assert_includes response.body, I18n.t("pluggy_items.errors.item_already_connected")

      patch pluggy_item_url(other), params: { pluggy_item: { pluggy_item_id: "item-1" } }, as: :turbo_stream
      assert_includes response.body, I18n.t("pluggy_items.errors.item_already_connected")
    end
    assert_equal "item-itau", other.reload.pluggy_item_id
  end

  test "an edit is refused when what Pluggy was asked about changed meanwhile" do
    Provider::Pluggy.any_instance.stubs(:get_item).with { PluggyItem.find(@item.id).update!(pluggy_item_id: "item-new") }
                    .returns({ clientUserId: "pluggy_#{@family.id}" }.with_indifferent_access)

    patch pluggy_item_url(@item), params: { pluggy_item: { client_secret: "new_secret" } }, as: :turbo_stream

    assert_includes response.body, I18n.t("pluggy_items.errors.connection_changed")
    assert_equal %w[item-new test_secret], @item.reload.values_at(:pluggy_item_id, :client_secret)
  end

  test "the accounts page does not look up the syncs of each connection on its own" do
    @item.syncs.create!(status: "completed")

    lookups = []
    record = ->(*, payload) { lookups << payload[:sql] if payload[:sql].include?('FROM "syncs" WHERE "syncs"."syncable_id" = ') && payload[:binds].any? { |bind| bind.try(:value) == "PluggyItem" } }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { get accounts_url }

    assert_response :success
    assert_empty lookups
  end

  test "a new connection can copy the credentials of one the user owns" do
    @item.update!(owner: users(:family_admin))
    stub_upstream_item(clientUserId: "pluggy_#{@family.id}")

    post pluggy_items_url, params: { pluggy_item: { name: "Itaú", pluggy_item_id: "item-itau", credentials_from: @item.id } }

    assert_equal %w[test_client test_secret], @family.pluggy_items.find_by!(pluggy_item_id: "item-itau").then { |item| [ item.client_id, item.client_secret ] }
  end

  test "a secret typed in the form wins over the connection chosen to copy from" do
    @item.update!(owner: users(:family_admin))
    stub_upstream_item(clientUserId: "pluggy_#{@family.id}")

    post pluggy_items_url, params: { pluggy_item: new_item_params(client_id: "test_client", client_secret: "renewed", credentials_from: @item.id) }

    assert_equal "renewed", @family.pluggy_items.find_by!(pluggy_item_id: "item-itau").client_secret
  end

  test "a form sent back with an error keeps the connection to copy from, and not its secret" do
    @item.update!(owner: users(:family_admin))
    Provider::Pluggy.any_instance.stubs(:get_item).raises(Provider::Pluggy::Error.new("Not found", :not_found))

    post pluggy_items_url, params: { pluggy_item: { name: "Itaú", pluggy_item_id: "item-typo", credentials_from: @item.id } }, as: :turbo_stream

    assert_select "select[name='pluggy_item[credentials_from]'] option[selected][value='#{@item.id}']"
    assert_not_includes response.body, "test_secret"
  end

  test "another member's credentials are neither offered nor copied" do
    @item.update!(owner: users(:family_member))
    Provider::Pluggy.any_instance.expects(:get_item).never

    post pluggy_items_url, params: { pluggy_item: { name: "Itaú", pluggy_item_id: "item-itau", credentials_from: @item.id } }, as: :turbo_stream

    assert_includes response.body, I18n.t("pluggy_items.errors.credentials_required")
    assert_select "select[name='pluggy_item[credentials_from]']", 0
  end

  test "a new secret goes to the owner's other connections that used the old one, and nowhere else" do
    connect = ->(id, **attributes) { @family.pluggy_items.create!({ name: id, client_id: "test_client", client_secret: "test_secret", pluggy_item_id: id }.merge(attributes)) }
    @item.update!(owner: users(:family_admin))
    sibling = connect.("item-2", owner: users(:family_admin))
    other_application = connect.("item-3", owner: users(:family_admin), client_id: "other_client")
    other_member = connect.("item-4", owner: users(:family_member))
    added_meanwhile = nil
    Provider::Pluggy.any_instance.stubs(:get_item).with { added_meanwhile ||= connect.("item-5", owner: users(:family_admin)) }
      .returns({ clientUserId: "pluggy_#{@family.id}" }.with_indifferent_access)

    patch pluggy_item_url(@item), params: { pluggy_item: { client_secret: "new_secret" } }, as: :turbo_stream

    assert_equal %w[new_secret] * 3, [ @item, sibling, added_meanwhile ].map { |item| item.reload.client_secret }
    assert_equal [ 1, 1, 1, 0, 0 ], [ @item, sibling, added_meanwhile, other_application, other_member ].map { |item| item.syncs.count }
    assert_equal %w[test_secret] * 2, [ other_application, other_member ].map { |item| item.reload.client_secret }
  end

  test "credentials of another application stay on the connection they were typed for" do
    @item.update!(owner: users(:family_admin))
    sibling = @family.pluggy_items.create!(name: "Itaú", owner: users(:family_admin), client_id: "test_client", client_secret: "test_secret", pluggy_item_id: "item-2")
    stub_upstream_item(clientUserId: "pluggy_#{@family.id}")

    patch pluggy_item_url(@item), params: { pluggy_item: { client_id: "new_client", client_secret: "new_secret" } }, as: :turbo_stream

    assert_equal "new_client", @item.reload.client_id
    assert_equal %w[test_client test_secret], sibling.reload.then { |item| [ item.client_id, item.client_secret ] }
  end

  test "adding an account leads to the Pluggy panel in Bank sync" do
    get select_accounts_pluggy_items_url(accountable_type: "Depository"), headers: { "Turbo-Frame" => "modal" }
    assert_select "turbo-frame#modal a[href=?]", settings_providers_path(pluggy: 1)

    get select_accounts_pluggy_items_url(accountable_type: "Depository")
    assert_redirected_to settings_providers_path(pluggy: 1)

    get settings_providers_url(pluggy: 1)
    assert_select "details#pluggy-connection[data-controller=auto-open][data-auto-open-param-value=pluggy]"
  end

  test "Pluggy is offered once for a new account, and once per connection for an existing one" do
    itau = @family.pluggy_items.create!(name: "Itaú", client_id: "c", client_secret: "s", pluggy_item_id: "item-itau")

    get new_depository_url(step: "method_select")
    assert_select "a[href*=?]", "pluggy_items/select_accounts", count: 1

    account = @family.accounts.create!(name: "Manual", balance: 0, currency: "BRL", accountable: Depository.new, owner: users(:family_admin))
    get select_provider_account_url(account)
    [ @item, itau ].each do |item|
      assert_select "a[href=?]", select_existing_account_pluggy_items_path(account_id: account.id, pluggy_item_id: item.id)
    end
  end

  test "an existing account is linked to the chosen connection's account, named as a sync names it" do
    newer = @family.pluggy_items.create!(name: "Itaú", client_id: "c", client_secret: "s", pluggy_item_id: "item-itau")
    account = @family.accounts.create!(name: "Manual", balance: 0, currency: "BRL", accountable: Depository.new, owner: users(:family_admin))
    Provider::Pluggy.any_instance.expects(:get_accounts)
      .returns([ { "id" => "acc-nu", "name" => "NU PAGAMENTOS SA", "type" => "BANK", "currencyCode" => "BRL", "balance" => 10 } ])

    post link_existing_account_pluggy_items_url, params: { pluggy_item_id: @item.id, account_id: account.id, provider_account_id: "acc-nu", pluggy_account_id: "acc-nu" }

    linked = @item.pluggy_accounts.find_by!(account_id: "acc-nu")
    assert_equal account, linked.current_account
    assert_equal "Test Pluggy · Account", linked.name
    assert_empty newer.pluggy_accounts
  end

  test "the setup form starts each account on the type Pluggy gives it" do
    savings = @item.pluggy_accounts.create!(account_id: "savings", name: "Poupança", account_type: "BANK", currency: "BRL", raw_payload: { "subtype" => "SAVINGS_ACCOUNT" })
    card = @item.pluggy_accounts.create!(account_id: "card", name: "Cartão", account_type: "CREDIT", currency: "BRL")

    get setup_accounts_pluggy_item_url(@item)

    assert_response :success
    assert_equal "savings", css_select("input[name='account_subtypes[#{savings.id}]']").first["value"]
    assert_equal "Depository", css_select("input[name='account_types[#{savings.id}]']").first["value"]
    assert_equal "CreditCard", css_select("input[name='account_types[#{card.id}]']").first["value"]
    # Its own name says which of the bank's products it is.
    @item.pluggy_accounts.find(card.id).update!(raw_payload: { "name" => "ultraviolet-black" })
    get setup_accounts_pluggy_item_url(@item)
    assert_includes response.body, "ultraviolet-black · BRL"
  end

  test "Pluggy Connect gets a token for the credentials typed, or copied from a connection the user owns" do
    @item.update!(owner: users(:family_admin))
    { "client" => "token-1", "test_client" => "token-2" }.each do |client_id, token|
      provider = mock("Provider::Pluggy")
      provider.expects(:connect_token).with(client_user_id: "pluggy_#{@family.id}", reconnect: false).returns(token)
      Provider::Pluggy.expects(:new).with(has_entries(client_id: client_id, client_secret: client_id.sub("client", "secret"))).returns(provider)
    end

    post connect_token_pluggy_items_url, params: { pluggy_item: { client_id: "client", client_secret: "secret" } }
    assert_equal "token-1", response.parsed_body["access_token"]
    assert_equal "no-store", response.headers["Cache-Control"]

    post connect_token_pluggy_items_url, params: { pluggy_item: { credentials_from: @item.id } }
    assert_equal "token-2", response.parsed_body["access_token"]
  end

  test "reconnecting gets a token for the connection's own item, and only for the family's connections" do
    Provider::Pluggy.any_instance.expects(:connect_token).with(client_user_id: "pluggy_#{@family.id}", reconnect: true).returns("token")
    post connect_token_pluggy_items_url, params: { pluggy_item: { reconnect: @item.id } }
    assert_equal "token", response.parsed_body["access_token"]

    foreign = families(:empty).pluggy_items.create!(name: "Other", client_id: "c", client_secret: "s", pluggy_item_id: "item-x")
    post connect_token_pluggy_items_url, params: { pluggy_item: { reconnect: foreign.id } }
    assert_response :not_found
  end

  test "only a bank connected through Pluggy Connect offers to reconnect" do
    get settings_providers_url
    assert_select "[data-action='pluggy#reconnect']", 0

    @item.update!(raw_institution_payload: { "id" => 201 })
    get settings_providers_url
    assert_select "[data-action='pluggy#reconnect']", 1
    assert_select "[data-pluggy-reconnect-id-value=?][data-pluggy-sync-url-value=?]", @item.id, sync_pluggy_item_path(@item, source: "panel")
  end

  test "deleting removes nothing while Pluggy cannot be reached" do
    @item.update!(raw_institution_payload: { "id" => 201 })
    AccountProvider.create!(account: accounts(:depository), provider: pluggy_accounts(:one))
    Provider::Pluggy.any_instance.stubs(:get_item).raises(Provider::Pluggy::Error.new("offline", :network_error))

    assert_no_difference("AccountProvider.count") { delete pluggy_item_url(@item) }
    assert_equal I18n.t("pluggy_items.destroy.pluggy_unreachable"), flash[:alert]
    assert_not @item.reload.scheduled_for_deletion

    stub_upstream_item
    Provider::Pluggy.any_instance.expects(:delete_item).once
    assert_difference("AccountProvider.count", -1) { delete pluggy_item_url(@item) }
    assert @item.reload.scheduled_for_deletion
  end

  test "deleting a connection Pluggy refuses to delete says the bank login is still there" do
    @item.update!(raw_institution_payload: { "id" => 201 })
    Provider::Pluggy.any_instance.stubs(:get_item).raises(Provider::Pluggy::AuthenticationError.new("expired", :client_secret_expired))

    delete pluggy_item_url(@item)

    assert @item.reload.scheduled_for_deletion
    assert_equal I18n.t("pluggy_items.destroy.login_kept"), flash[:alert]
  end

  test "a connection given another Item ID while Pluggy deletes the first is kept" do
    @item.update!(raw_institution_payload: { "id" => 201 })
    stub_upstream_item
    Provider::Pluggy.any_instance.stubs(:delete_item).with { PluggyItem.find(@item.id).update!(pluggy_item_id: "item-new") }

    delete pluggy_item_url(@item)

    assert_not @item.reload.scheduled_for_deletion
    assert_equal I18n.t("pluggy_items.destroy.connection_changed"), flash[:alert]
  end

  test "without a token, Pluggy Connect gets the reason" do
    post connect_token_pluggy_items_url, params: { pluggy_item: { client_id: "client" } }
    assert_response :unprocessable_entity
    assert_equal I18n.t("pluggy_items.errors.credentials_required"), response.parsed_body["error"]

    Provider::Pluggy.any_instance.stubs(:connect_token).raises(Provider::Pluggy::AuthenticationError.new("Pluggy did not accept them", :unauthorized))
    assert_difference -> { DebugLogEntry.where(provider_key: "pluggy", family: @family).count }, 1 do
      post connect_token_pluggy_items_url, params: { pluggy_item: { client_id: "client", client_secret: "secret" } }
    end
    assert_equal "Pluggy did not accept them", response.parsed_body["error"]
  end

  test "the page of providers does not ask Pluggy for a token" do
    Provider::Pluggy.any_instance.expects(:connect_token).never

    get settings_providers_url

    assert_select "[data-controller=pluggy][data-pluggy-token-url-value=?]", connect_token_pluggy_items_path
  end

  test "a member who is not an admin can neither add, change, delete nor open Pluggy Connect" do
    sign_in users(:family_member)
    Provider::Pluggy.any_instance.expects(:get_item).never
    Provider::Pluggy.any_instance.expects(:connect_token).never

    assert_no_difference "PluggyItem.active.count" do
      post pluggy_items_url, params: { pluggy_item: new_item_params }
      patch pluggy_item_url(@item), params: { pluggy_item: { name: "Changed" } }
      delete pluggy_item_url(@item)
      post connect_token_pluggy_items_url, params: { pluggy_item: { client_id: "client", client_secret: "secret" } }
    end
    assert_equal "Test Pluggy", @item.reload.name
  end

  private

    def new_item_params(**overrides)
      { name: "Itaú", client_id: "client", client_secret: "secret", pluggy_item_id: "item-itau" }.merge(overrides)
    end

    def stub_upstream_item(**attributes)
      Provider::Pluggy.any_instance.stubs(:get_item).returns({ id: "item-itau", connector: { id: 201 } }.merge(attributes).with_indifferent_access)
    end
end
