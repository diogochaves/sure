# frozen_string_literal: true

require "test_helper"

# The shared syncer has its own tests; these are Pluggy's part of it.
class PluggyItem::SyncerTest < ActiveSupport::TestCase
  setup { @item = pluggy_items(:one) }

  test "rejected credentials, and an expired secret, each fail the sync with their own message" do
    { unauthorized: "credentials_invalid", client_secret_expired: "client_secret_expired" }.each do |error_type, message|
      PluggyItem.any_instance.stubs(:import_latest_pluggy_data).raises(Provider::Pluggy::AuthenticationError.new("no", error_type))

      sync = @item.syncs.create!
      sync.perform

      assert_predicate sync.reload, :failed?
      assert_equal I18n.t("pluggy_items.syncer.#{message}"), sync.sync_stats.dig("errors", 0, "message")
    end
  end

  test "imported accounts wait for the user to set them up" do
    PluggyItem::Importer.any_instance.stubs(:import).returns(success: true)

    assert_no_difference "Account.count" do
      @item.syncs.create!.perform
    end

    assert @item.reload.pending_account_setup
    assert_equal 1, @item.unlinked_accounts_count
  end

  test "a connection's warning goes in the sync's summary" do
    PluggyItem.any_instance.stubs(:import_latest_pluggy_data).returns(success: true)
    @item.update!(upstream_updated_at: 5.days.ago)

    sync = @item.syncs.create!
    sync.perform

    assert_equal 1, sync.reload.sync_stats["data_warnings"]
    assert_equal "Bank not updated for 5 days", sync.sync_stats["data_quality_details"].sole["message"]
  end

  test "a sync takes what Pluggy answers to entries on the linked accounts" do
    bank = accounts(:depository)
    card = accounts(:credit_card)
    AccountProvider.create!(account: bank, provider: pluggy_accounts(:one))
    AccountProvider.create!(account: card, provider: @item.pluggy_accounts.create!(account_id: "pa-2", name: "Card", currency: "BRL", account_type: "CREDIT"))
    @item.update!(status: :requires_update)

    Provider::Pluggy.any_instance.stubs(:get_item).returns({ "id" => "item-1", "status" => "UPDATED", "connector" => { "id" => 200 } })
    Provider::Pluggy.any_instance.stubs(:get_accounts).returns([
      { "id" => "pa-1", "type" => "BANK", "subtype" => "CHECKING_ACCOUNT", "name" => "Conta", "balance" => 1000.0, "currencyCode" => "BRL" },
      { "id" => "pa-2", "type" => "CREDIT", "subtype" => "CREDIT_CARD", "name" => "Cartão", "balance" => 300.0, "currencyCode" => "BRL" }
    ])
    { "pa-1" => -42.0, "pa-2" => 30.0 }.each do |account_id, amount|
      Provider::Pluggy.any_instance.stubs(:get_account_transactions).with(has_entries(account_id: account_id)).returns([
        { "id" => "tx-#{account_id}", "amount" => amount, "status" => "POSTED", "date" => 2.days.ago.iso8601, "currencyCode" => "BRL", "description" => "Compra" }
      ])
    end

    @item.syncs.create!.perform

    assert_predicate @item.reload, :good?
    # Money out of either account is positive in Sure.
    assert_equal 42, bank.entries.find_by!(external_id: "tx-pa-1", source: "pluggy").amount
    assert_equal 30, card.entries.find_by!(external_id: "tx-pa-2", source: "pluggy").amount
  end
end
