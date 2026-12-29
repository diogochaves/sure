# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

class PluggyAccount::ProcessorTest < ActiveSupport::TestCase
  include PluggyTestHelper

  setup do
    @pluggy_account = create_pluggy_account(current_balance: 432.1, raw_transactions_payload: [ row("tx-1") ], transactions_window_start: Date.new(2026, 11, 1))
    @account = link_pluggy_account(@pluggy_account)
  end

  test "the account gets its transactions and Pluggy's balance, and counts as read up to what Pluggy had" do
    as_of = Time.zone.parse("2026-12-10 09:00")
    @pluggy_account.update!(transactions_as_of: as_of)
    freeze_time do
      assert_equal({ success: true }, process)

      assert_equal [ 432.1, 432.1 ], @account.reload.values_at(:balance, :cash_balance)
      assert_equal 432.1, @account.valuations.current_anchor.first.entry.amount
      assert_equal 10, @account.entries.find_by!(external_id: "tx-1").amount
      assert_equal as_of, @pluggy_account.reload.transactions_synced_at
    end
  end

  test "a card's balance is what is owed, and a loan's is negated to match" do
    card = create_pluggy_account(pluggy_item: @pluggy_account.pluggy_item, account_id: "card", account_type: "CREDIT", current_balance: 1200, raw_transactions_payload: [])
    loan = create_pluggy_account(pluggy_item: @pluggy_account.pluggy_item, account_id: "loan", current_balance: -900, raw_transactions_payload: [])
    accounts = [ link_pluggy_account(card, accountable: CreditCard.new), link_pluggy_account(loan, accountable: Loan.new) ]

    [ card, loan ].each { |pluggy_account| process(pluggy_account) }

    assert_equal [ 1200, 900 ], accounts.map { |account| account.reload.balance }
  end

  test "the account takes Pluggy's currency before its rows are booked" do
    @account.update!(currency: "USD")

    process

    assert_equal "BRL", @account.reload.currency
    assert_equal "BRL", @account.entries.find_by!(external_id: "tx-1").currency
  end

  test "an account with a row that could not be booked does not count as read, but gets its balance" do
    Account::ProviderImportAdapter.any_instance.stubs(:import_transaction).raises(ActiveRecord::RecordInvalid)

    assert_logs { assert_equal({ success: false }, process) }

    assert_nil @pluggy_account.reload.transactions_synced_at
    assert_equal 432.1, @account.reload.balance
  end

  # Moving the anchor would hide a difference that the missing rows explain.
  test "only a complete import may move an earlier anchor forward" do
    Account.any_instance.expects(:set_current_balance).with(432.1, has_entries(reuse_explained_anchor: false)).returns(stub(success?: true))
    @pluggy_account.update!(raw_transactions_payload: nil)
    process

    Account.any_instance.expects(:set_current_balance).with(432.1, has_entries(reuse_explained_anchor: true)).returns(stub(success?: true))
    @pluggy_account.update!(raw_transactions_payload: [])
    process
  end

  test "an account that was not read in this sync is not a failure, and does not count as read" do
    @pluggy_account.update!(raw_transactions_payload: nil)

    assert_no_difference("DebugLogEntry.count") { assert_equal({ success: true }, process) }
    assert_nil @pluggy_account.reload.transactions_synced_at
  end

  test "rows that can never be booked, or in an unknown currency, are logged once and do not fail the account" do
    [ row("no-amount", amount: nil), row("unknown").merge(currencyCode: "XXZ") ].each do |odd_row|
      @pluggy_account.update!(raw_transactions_payload: [ odd_row ])

      assert_logs { 2.times { assert_equal({ success: true }, process) } }
    end
  end

  test "the account's balances are worked out by the sync that follows, not once more here" do
    Account.any_instance.expects(:sync_later).never

    process
  end

  test "rows whose type disagrees with their sign are booked by the sign and logged" do
    @pluggy_account.update!(raw_transactions_payload: [ row("tx-1").merge(type: "CREDIT") ])

    assert_logs { assert_equal({ success: true }, process) }
    assert_equal 10, @account.entries.find_by!(external_id: "tx-1").amount
    assert_equal [ "tx-1" ], DebugLogEntry.where(provider_key: "pluggy").last.metadata["transaction_ids"]
  end

  test "what Pluggy stopped reporting is removed only when every row was booked" do
    @pluggy_account.update!(raw_transactions_payload: [ row("first").merge(date: "2026-12-01"), row("gone") ])
    process
    @pluggy_account.update!(raw_transactions_payload: [ row("first").merge(date: "2026-12-01"), row("new", amount: -20) ])

    Account::ProviderImportAdapter.any_instance.stubs(:import_transaction).raises(ActiveRecord::RecordInvalid)
    process
    assert @account.entries.exists?(external_id: "gone")

    Account::ProviderImportAdapter.any_instance.unstub(:import_transaction)
    process
    assert_equal %w[first new], @account.entries.where(source: "pluggy").order(:external_id).pluck(:external_id)
  end

  test "an account without a balance keeps the one it had" do
    @account.update!(balance: 5)
    @pluggy_account.update!(current_balance: nil)

    assert_equal({ success: true }, process)
    assert_equal 5, @account.reload.balance
  end

  test "a row that takes over an entry typed by hand leaves the balance updated" do
    typed = @account.entries.create!(name: "Padaria", date: "2026-12-10", amount: 10, currency: "BRL", entryable: Transaction.new)

    assert_equal({ success: true }, process)

    assert_equal "tx-1", typed.reload.external_id
    assert_equal 432.1, @account.reload.balance
  end

  test "an unexpected failure is logged and answered, not raised" do
    PluggyAccount::Transactions::Processor.any_instance.stubs(:process).raises(StandardError, "boom")

    assert_logs { assert_equal({ success: false }, process) }
  end

  private

    def process(pluggy_account = @pluggy_account)
      PluggyAccount::Processor.new(pluggy_account).process
    end

    def row(id, amount: -10)
      { id: id, amount: amount, currencyCode: "BRL", status: "POSTED", date: "2026-12-10T12:00:00.000Z", description: "Compra" }
    end

    def assert_logs(&)
      assert_difference(-> { DebugLogEntry.where(provider_key: "pluggy", level: "warn").count }, 1, &)
    end
end
