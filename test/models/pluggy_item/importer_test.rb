# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

class PluggyItem::ImporterTest < ActiveSupport::TestCase
  include PluggyTestHelper

  setup do
    @item = create_pluggy_item
    @provider = mock("PluggyItem::Provider")
  end

  test "an import keeps the bank, each account and its transactions as Pluggy sent them" do
    transactions = [ { "id" => "tx-1", "amount" => -50.0, "date" => "2026-01-01" } ]
    stub_item("connector" => { "id" => 201, "name" => "Example Bank", "institutionUrl" => "https://www.bank.example", "primaryColor" => "EF294B" })
    stub_accounts(bank("acc-1", "balance" => 100.0))
    @provider.expects(:get_account_transactions).with(account_id: "acc-1", date_from: nil).returns(transactions)

    assert_no_difference("Entry.count") { assert_equal({ success: true, accounts: 1, accounts_failed: 0 }, import) }

    assert_equal [ "Example Bank", "bank.example", "https://www.bank.example", "#EF294B" ],
                 @item.reload.values_at(:institution_name, :institution_domain, :institution_url, :institution_color)
    account = @item.pluggy_accounts.sole
    assert_equal 100, account.current_balance
    assert_equal transactions, account.raw_transactions_payload
  end

  test "an account is named after its connection and kind, in the family's language" do
    @item.family.update!(locale: "en")
    @item.update!(name: "Nubank · Maria")
    stub_item
    stub_accounts(bank("checking"), bank("savings", "subtype" => "SAVINGS_ACCOUNT"), card("card", "name" => "ultraviolet-black"),
                  { "id" => "other", "name" => "Conta Global", "type" => "OTHER" })
    stub_transactions

    import

    assert_equal({ "checking" => "Nubank · Maria · Account", "savings" => "Nubank · Maria · Savings",
                   "card" => "Nubank · Maria · Card", "other" => "Conta Global" }, @item.pluggy_accounts.pluck(:account_id, :name).to_h)
    assert_equal "ultraviolet-black", @item.pluggy_accounts.find_by!(account_id: "card").raw_payload["name"]
  end

  test "two accounts of a kind are told apart by the end of their numbers" do
    stub_item
    stub_accounts(card("a", "number" => "xxxx 1111"), card("b", "number" => "2222"))
    stub_transactions

    import

    assert_equal [ "Nubank · Card 1111", "Nubank · Card 2222" ], @item.pluggy_accounts.order(:account_id).pluck(:name)
  end

  test "Meu Pluggy is not taken for the bank" do
    @item.update!(institution_name: "MeuPluggy")
    stub_item("connector" => { "id" => PluggyItem::MEU_PLUGGY_CONNECTOR_ID, "name" => "MeuPluggy", "institutionUrl" => "https://meu.pluggy.ai" })
    stub_accounts

    import

    assert_equal [ nil, nil ], @item.reload.values_at(:institution_name, :institution_domain)
  end

  test "an account is read in full until its transactions are booked, then from shortly before its last read" do
    synced = { transactions_synced_at: Time.zone.parse("2026-12-06 10:00") }
    booked = create_pluggy_account(pluggy_item: @item, account_id: "booked", **synced)
    link_pluggy_account(booked).entries.create!(name: "Café", date: "2026-12-01", amount: 5, currency: "BRL", source: "pluggy", external_id: "tx", entryable: Transaction.new)
    link_pluggy_account(create_pluggy_account(pluggy_item: @item, account_id: "just-linked", **synced))
    stub_item
    stub_accounts(bank("booked"), bank("just-linked"), bank("new"))
    @provider.expects(:get_account_transactions).with(account_id: "booked", date_from: Date.new(2026, 10, 7)).returns([])
    @provider.expects(:get_account_transactions).with(account_id: "just-linked", date_from: nil).returns([])
    @provider.expects(:get_account_transactions).with(account_id: "new", date_from: nil).returns([])

    import
  end

  test "a sync with its own start reads every account from there" do
    stub_item
    stub_accounts(bank("acc-1"))
    @provider.expects(:get_account_transactions).with(account_id: "acc-1", date_from: Date.new(2026, 9, 1)).returns([])

    import(sync_start_date: Date.new(2026, 9, 1))
  end

  test "an account that fails is logged and does not stop the others" do
    stub_item
    stub_accounts(bank("bad"), bank("good"))
    @provider.stubs(:get_account_transactions).with(account_id: "bad", date_from: nil).raises(Provider::Pluggy::Error.new("too long", :incomplete_pagination))
    @provider.stubs(:get_account_transactions).with(account_id: "good", date_from: nil).returns([ { "id" => "tx" } ])

    assert_logs("warn") { assert_equal({ success: false, accounts: 2, accounts_failed: 1 }, import) }

    assert_equal [ nil, [ { "id" => "tx" } ] ], @item.pluggy_accounts.order(:account_id).map(&:raw_transactions_payload)
  end

  test "an account that was not read in this sync is left without its old snapshot" do
    old = { raw_transactions_payload: [ { "id" => "tx-old" } ] }
    omitted = create_pluggy_account(pluggy_item: @item, account_id: "omitted", **old)
    link_pluggy_account(omitted)
    failed = create_pluggy_account(pluggy_item: @item, account_id: "failed", **old)
    stub_item
    stub_accounts(bank("failed"))
    @provider.stubs(:get_account_transactions).raises(SocketError)

    import

    assert_nil omitted.reload.raw_transactions_payload
    assert_nil failed.reload.raw_transactions_payload
  end

  test "an account Pluggy stopped listing is deleted, unless it is linked" do
    gone = create_pluggy_account(pluggy_item: @item, account_id: "gone")
    linked = create_pluggy_account(pluggy_item: @item, account_id: "linked")
    link_pluggy_account(linked)
    stub_item
    stub_accounts(bank("current"))
    stub_transactions

    assert_logs("warn") { import }

    assert_not PluggyAccount.exists?(gone.id)
    assert PluggyAccount.exists?(linked.id)
  end

  test "a linked account Pluggy stopped listing is left without this sync's transactions and balance" do
    link_pluggy_account(gone = create_pluggy_account(pluggy_item: @item, account_id: "gone", current_balance: 10, raw_transactions_payload: []))
    stub_item
    stub_accounts bank("listed")
    stub_transactions

    import

    assert_equal [ nil, nil ], gone.reload.values_at(:current_balance, :raw_transactions_payload)
    assert_equal 1, @item.pluggy_accounts.find_by!(account_id: "listed").current_balance
  end

  test "a consent date that cannot be read does not hide a failed login" do
    assert_equal :login_error, PluggyItem.attention_reason("status" => "LOGIN_ERROR", "consentExpiresAt" => "garbage")
  end

  test "an empty list, or a login that needs the user, deletes no account" do
    kept = create_pluggy_account(pluggy_item: @item, account_id: "kept")
    stub_transactions

    stub_item
    stub_accounts
    import
    stub_item("status" => "LOGIN_ERROR")
    stub_accounts(bank("current"))
    import

    assert PluggyAccount.exists?(kept.id)
  end

  test "refused credentials mark the connection and stop the import" do
    @provider.stubs(:get_item).raises(Provider::Pluggy::AuthenticationError.new("401", :invalid_credentials))

    assert_logs("error") { assert_raises(Provider::Pluggy::AuthenticationError) { import } }

    assert_predicate @item.reload, :requires_update?
  end

  test "a login only the user can fix marks the connection, still imports, and is logged once" do
    stub_transactions
    {
      { "status" => "LOGIN_ERROR", "executionStatus" => "INVALID_CREDENTIALS" } => :login_error,
      { "status" => "OUTDATED", "executionStatus" => "USER_AUTHORIZATION_REVOKED" } => :user_action_required,
      { "status" => "WAITING_USER_INPUT" } => :waiting_user_input,
      { "status" => "UPDATED", "consentExpiresAt" => 1.day.ago.iso8601 } => :consent_expired
    }.each do |status, reason|
      @item.update!(status: :good)
      stub_item(status)
      stub_accounts(bank("acc-1"))

      assert_logs("warn") { assert import[:success], reason }
      assert_equal reason.to_s, DebugLogEntry.where(provider_key: "pluggy").order(:created_at).last.metadata["reason"]
      assert_predicate @item.reload, :requires_update?, reason

      assert_no_difference("DebugLogEntry.count") { import }
    end
  end

  test "the consent's end and the bank's last update are kept" do
    stub_item("consentExpiresAt" => "2027-06-20T12:00:00.000Z", "lastUpdatedAt" => "2026-12-08T20:00:00.000Z")
    stub_accounts
    import
    assert_equal [ Time.utc(2027, 6, 20, 12), Time.utc(2026, 12, 8, 20) ], [ @item.consent_expires_at, @item.upstream_updated_at ]

    stub_item("consentExpiresAt" => nil, "lastUpdatedAt" => "not a date")
    import
    assert_equal [ nil, nil ], [ @item.consent_expires_at, @item.upstream_updated_at ]
  end

  test "a login Pluggy can keep updating clears the mark" do
    stub_accounts
    [
      { "status" => "UPDATED", "executionStatus" => "SUCCESS", "consentExpiresAt" => 1.year.from_now.iso8601 },
      { "status" => "OUTDATED", "executionStatus" => "SITE_NOT_AVAILABLE" },
      { "status" => "UPDATED", "consentExpiresAt" => "not a date" }
    ].each do |status|
      @item.update!(status: :requires_update)
      stub_item(status)
      import
      assert_predicate @item.reload, :good?, status.inspect
    end
  end

  private

    def import(**options)
      PluggyItem::Importer.new(@item, pluggy_provider: @provider, **options).import
    end

    def stub_item(attributes = {})
      @provider.stubs(:get_item).returns({ "connector" => { "id" => 201, "name" => "Nubank" } }.merge(attributes))
    end

    def stub_accounts(*accounts)
      @provider.stubs(:get_accounts).returns(accounts)
    end

    def stub_transactions
      @provider.stubs(:get_account_transactions).returns([])
    end

    def bank(id, attributes = {})
      { "id" => id, "name" => "Nu Pagamentos S.A.", "type" => "BANK", "subtype" => "CHECKING_ACCOUNT", "currencyCode" => "BRL", "balance" => 1.0 }.merge(attributes)
    end

    def card(id, attributes = {})
      { "id" => id, "name" => "BANDEIRADO", "type" => "CREDIT", "currencyCode" => "BRL", "balance" => 1.0 }.merge(attributes)
    end

    def assert_logs(level, &)
      assert_difference(-> { DebugLogEntry.where(provider_key: "pluggy", level: level).count }, 1, &)
    end
end
