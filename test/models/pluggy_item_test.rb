# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

class PluggyItemTest < ActiveSupport::TestCase
  include PluggyTestHelper

  test "a connection needs a name, a client id and a secret to be created" do
    item = PluggyItem.new(family: families(:dylan_family))

    assert_not item.valid?
    assert_equal %i[client_id client_secret name], item.errors.attribute_names.sort
  end

  test "credentials_configured? needs both the client id and the secret" do
    assert PluggyItem.new(client_id: "c", client_secret: "s").credentials_configured?
    assert_not PluggyItem.new(client_id: "c").credentials_configured?
    assert_not PluggyItem.new(client_secret: "s").credentials_configured?
  end

  test "a pasted Item ID loses the spaces around it" do
    assert_equal "item-9", PluggyItem.new(pluggy_item_id: " item-9\n").pluggy_item_id
    assert_nil PluggyItem.new(pluggy_item_id: "  ").pluggy_item_id
  end

  test "only an admin may add a connection, since its credentials reach every bank of their application" do
    assert_not PluggyItem.member_connectable?
  end

  test "the API is called with the connection's own Item ID and credentials" do
    item = PluggyItem.new(client_id: "c", client_secret: "s", pluggy_item_id: "item-1")
    credentials = { client_id: "c", client_secret: "s" }
    Provider::Pluggy.expects(:get_item).with(item_id: "item-1", **credentials)
    Provider::Pluggy.expects(:get_accounts).with(item_id: "item-1", **credentials)
    Provider::Pluggy.expects(:get_account_transactions).with(account_id: "acc-1", date_from: nil, **credentials)

    item.pluggy_provider.get_item
    item.pluggy_provider.get_accounts
    item.pluggy_provider.get_account_transactions(account_id: "acc-1")
  end

  test "a connection without credentials is not imported" do
    PluggyItem::Importer.expects(:new).never

    assert_raises(RuntimeError) { PluggyItem.new.import_latest_pluggy_data }
  end

  test "the linked accounts the user has not disabled are processed" do
    item = create_pluggy_item
    active, disabled, _unlinked = %w[active disabled unlinked].map { |id| create_pluggy_account(pluggy_item: item, account_id: id, raw_transactions_payload: []) }
    link_pluggy_account(active)
    link_pluggy_account(disabled).disable!

    assert_equal [ { success: true } ], item.process_accounts
    assert active.reload.transactions_synced_at
    assert_nil disabled.reload.transactions_synced_at
  end

  test "an account whose sync cannot be scheduled is logged, and the others go on" do
    item = create_pluggy_item
    %w[a b].each { |id| link_pluggy_account(create_pluggy_account(pluggy_item: item, account_id: id)) }
    Account.any_instance.stubs(:sync_later).raises(StandardError, "queue down").then.returns(true)

    results = nil
    assert_difference(-> { DebugLogEntry.where(provider_key: "pluggy", level: "error").count }, 1) { results = item.schedule_account_syncs }
    assert_equal [ false, true ], results.pluck(:success)
  end
end
