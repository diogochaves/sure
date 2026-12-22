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

  test "an Item ID that cannot be used says why" do
    item = pluggy_items(:one)
    family = item.family
    build = ->(**attributes) { family.pluggy_items.build({ name: "Itaú", client_id: "c", client_secret: "s", pluggy_item_id: "item-2" }.merge(attributes)) }

    Provider::Pluggy.any_instance.expects(:get_item).never
    assert_equal :item_id_required, build.(pluggy_item_id: " ").upstream_item_problem
    assert_equal :credentials_required, build.(client_secret: nil).upstream_item_problem
    assert_equal :item_already_connected, build.(pluggy_item_id: item.pluggy_item_id).upstream_item_problem

    {
      Provider::Pluggy::Error.new("x", :not_found) => :item_not_found,
      Provider::Pluggy::Error.new("x", :bad_request) => :item_not_found,
      Provider::Pluggy::Error.new("x", :server_error) => :pluggy_unreachable,
      Provider::Pluggy::Error.new("x", :network_error) => :pluggy_unreachable,
      Provider::Pluggy::AuthenticationError.new("x", :access_forbidden) => :access_forbidden,
      Provider::Pluggy::AuthenticationError.new("x", :unauthorized) => :invalid_credentials,
      Provider::Pluggy::AuthenticationError.new("x", :client_secret_expired) => :client_secret_expired
    }.each do |error, problem|
      Provider::Pluggy.any_instance.stubs(:get_item).raises(error)
      assert_equal problem, build.().upstream_item_problem
    end
  end

  test "a connection moved to another family can still get new credentials, and not another family's item" do
    item = pluggy_items(:one)
    Provider::Pluggy.any_instance.stubs(:get_item).returns({ clientUserId: "pluggy_former-family", connector: { id: 201 } }.with_indifferent_access)

    item.client_secret = "renewed"
    assert_nil item.upstream_item_problem

    item.pluggy_item_id = "item-2"
    assert_equal :item_not_owned, item.upstream_item_problem
  end

  test "an item is this family's when it carries the family's id, or comes from Meu Pluggy without one" do
    item = pluggy_items(:one)
    meu_pluggy = { id: PluggyItem::MEU_PLUGGY_CONNECTOR_ID }
    owned = ->(client_user_id, connector) { item.owns_upstream_item?({ clientUserId: client_user_id, connector: connector }.with_indifferent_access) }

    assert owned.("pluggy_#{item.family_id}", { id: 201 })
    assert owned.(nil, meu_pluggy)
    assert_not owned.("pluggy_other", { id: 201 })
    assert_not owned.("pluggy_other", meu_pluggy)
    assert_not owned.(nil, { id: 201 })
  end

  test "only a bank connected through Pluggy Connect can be reconnected" do
    item = pluggy_items(:one)

    item.raw_institution_payload = nil
    assert_not item.reconnectable?
    item.raw_institution_payload = { "id" => PluggyItem::MEU_PLUGGY_CONNECTOR_ID }
    assert_not item.reconnectable?
    item.raw_institution_payload = { "id" => 201 }
    assert item.reconnectable?
  end

  test "an item Pluggy Connect created is deleted at Pluggy, and one from Meu Pluggy is not" do
    item = pluggy_items(:one)
    item.update!(raw_institution_payload: nil)
    stub_connector(201)
    Provider::Pluggy.any_instance.expects(:delete_item).once
    assert_equal :done, item.delete_upstream_item

    stub_connector(PluggyItem::MEU_PLUGGY_CONNECTOR_ID)
    assert_equal :done, item.delete_upstream_item

    # Once a sync has read that, Pluggy does not even have to answer.
    item.update!(raw_institution_payload: { "id" => PluggyItem::MEU_PLUGGY_CONNECTOR_ID })
    Provider::Pluggy.any_instance.stubs(:get_item).raises(Provider::Pluggy::Error.new("offline", :network_error))
    assert_equal :done, item.delete_upstream_item
  end

  test "deleting at Pluggy can be tried again only when Pluggy may answer later" do
    item = pluggy_items(:one)
    item.update!(raw_institution_payload: nil)
    stub_connector(201)
    {
      Provider::Pluggy::Error.new("busy", :rate_limited) => [ :unreachable, 1 ],
      Provider::Pluggy::Error.new("502", :server_error) => [ :unreachable, 1 ],
      Provider::Pluggy::Error.new("offline", :network_error) => [ :unreachable, 1 ],
      Provider::Pluggy::Error.new("proxy", :unreadable) => [ :unreachable, 1 ],
      Provider::Pluggy::AuthenticationError.new("address", :access_forbidden) => [ :unreachable, 1 ],
      Provider::Pluggy::AuthenticationError.new("no", :unauthorized) => [ :refused, 1 ],
      Provider::Pluggy::Error.new("gone", :not_found) => [ :done, 0 ]
    }.each do |error, (result, logged)|
      Provider::Pluggy.any_instance.stubs(:delete_item).raises(error)
      assert_difference(-> { DebugLogEntry.where(provider_key: "pluggy").count }, logged) { assert_equal result, item.delete_upstream_item }
    end
  end

  test "another Item ID forgets what was read of the first, even what a sync wrote meanwhile" do
    item = pluggy_items(:one)
    item.update!(raw_institution_payload: nil)
    PluggyItem.find(item.id).update!(raw_institution_payload: { "id" => 201 })

    item.update!(name: "Renamed")
    assert_equal 201, PluggyItem.find(item.id).raw_institution_payload["id"]

    item.update!(pluggy_item_id: "item-2")
    assert_nil item.reload.raw_institution_payload
  end

  test "a connection deleted with its family goes even when Pluggy cannot be reached" do
    item = pluggy_items(:one)
    item.update!(raw_institution_payload: { "id" => 201 })
    Provider::Pluggy.any_instance.expects(:get_item).raises(Provider::Pluggy::Error.new("offline", :network_error))

    item.destroy!

    assert_not PluggyItem.exists?(item.id)
  end

  test "without an id, only a family's single connection is chosen" do
    item = pluggy_items(:one)
    assert_equal item, PluggyItem.resolve_for(family: item.family)

    other = item.family.pluggy_items.create!(name: "Itaú", client_id: "c", client_secret: "s", pluggy_item_id: "item-2")
    assert_nil PluggyItem.resolve_for(family: item.family)
    assert_equal other, PluggyItem.resolve_for(family: item.family, pluggy_item_id: other.id)
    assert_nil PluggyItem.resolve_for(family: families(:empty), pluggy_item_id: other.id)
  end

  test "a connection with the default name takes its bank's, and one the user named keeps it" do
    item = pluggy_items(:one)
    item.update!(name: "Pluggy connection", institution_name: "Itaú")
    item.name_after_institution!
    assert_equal "Itaú", item.name

    # Whatever language it was added in.
    item.update!(name: "Conexão Pluggy")
    item.name_after_institution!
    assert_equal "Itaú", item.name

    item.update!(name: "Conta da casa")
    item.name_after_institution!
    assert_equal "Conta da casa", item.name
  end

  test "a consent about to end, or a bank Pluggy stopped updating, warns" do
    travel_to Time.zone.local(2026, 12, 9, 12) do
      item = pluggy_items(:one)
      assert_nil item.connection_warning

      item.consent_expires_at = 10.days.from_now
      assert_equal({ code: :consent_expiring, count: 10, date: "December 19, 2026" }, item.connection_warning)

      item.assign_attributes(consent_expires_at: 15.days.from_now, upstream_updated_at: 4.days.ago)
      assert_equal({ code: :upstream_stale, count: 4 }, item.connection_warning)

      item.upstream_updated_at = 2.days.ago
      assert_nil item.connection_warning

      # The bank is up to date, and one of its linked accounts is not.
      pluggy_accounts(:one).update!(transactions_as_of: 1.day.ago)
      late = item.pluggy_accounts.create!(account_id: "late", name: "Cartão", currency: "BRL", transactions_as_of: 5.days.ago)
      assert_equal({ code: :accounts_stale, count: 5 }, item.reload.tap { |i| i.upstream_updated_at = 1.day.ago }.connection_warning)
      late.update!(transactions_as_of: 1.day.ago)
      assert_nil item.reload.connection_warning

      # What needs the user now says so by itself.
      item.assign_attributes(status: :requires_update, upstream_updated_at: 10.days.ago)
      assert_nil item.connection_warning
    end
  end

  test "the status line counts the accounts still to set up" do
    item = pluggy_items(:one)
    assert_equal "0 synced, 1 need setup", item.sync_status_summary

    AccountProvider.create!(account: accounts(:depository), provider: pluggy_accounts(:one))
    assert_equal "1 account synced", item.sync_status_summary

    assert_equal "No accounts found", create_pluggy_item(pluggy_item_id: "item-2").sync_status_summary
  end

  private

    def stub_connector(id)
      Provider::Pluggy.any_instance.stubs(:get_item).returns({ connector: { id: id } }.with_indifferent_access)
    end
end
