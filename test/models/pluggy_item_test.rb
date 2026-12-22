# frozen_string_literal: true

require "test_helper"

class PluggyItemTest < ActiveSupport::TestCase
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

  test "a pasted Item ID loses its spaces and capitals" do
    assert_equal "item-9", PluggyItem.new(pluggy_item_id: " Item-9\n").pluggy_item_id
    assert_nil PluggyItem.new(pluggy_item_id: "  ").pluggy_item_id
  end

  test "only an admin may add a connection, since its credentials reach every bank of their application" do
    assert_not PluggyItem.member_connectable?
  end

  test "the API is called with the connection's own Item ID and credentials, and only a sync waits and tries again" do
    item = PluggyItem.new(client_id: "c", client_secret: "s", pluggy_item_id: "item-1")
    Provider::Pluggy.expects(:new).with(client_id: "c", client_secret: "s", item_id: "item-1", retries: false)
    item.pluggy_provider

    Provider::Pluggy.expects(:new).with(client_id: "c", client_secret: "s", item_id: "item-1", retries: true)
    PluggyItem::Importer.new(item)

    assert_nil PluggyItem.new.pluggy_provider
  end

  test "a connection without credentials is not imported" do
    PluggyItem::Importer.expects(:new).never

    assert_raises(RuntimeError) { PluggyItem.new.import_latest_pluggy_data }
  end
end
