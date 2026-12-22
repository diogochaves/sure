# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

# A Pluggy card's balance counts the installments of the coming bills. Sure
# books them ahead, so its history and its projection only add up when today's
# balance leaves them out.
class PluggyAccount::CardBalanceTest < ActiveSupport::TestCase
  include PluggyTestHelper

  setup do
    travel_to Time.zone.local(2026, 6, 15, 12)
    @pluggy_account = create_pluggy_account(account_type: "CREDIT")
    @account = link_pluggy_account(@pluggy_account, accountable: CreditCard.new)
  end

  test "a paid bill closes at zero, and the projection is Pluggy's balance" do
    sync 160,
         row("may-purchase", 300, "2026-05-05"),
         row("may-bill-paid", -300, "2026-06-05"),
         row("open-bill", 100, "2026-06-10"),
         row("installment", 50, "2026-07-10", billPostDate: "2026-07-10", billId: "jul"),
         row("refund", -20, "2026-07-10", billPostDate: "2026-07-10", billId: "jul"),
         # On July's bill, but dated on the purchase: it moves there.
         row("old-installment", 30, "2026-05-22", installmentNumber: 3, purchaseDate: "2026-05-20", billId: "jul")
    Balance::Materializer.new(@account, strategy: :reverse).materialize_balances

    assert_equal 100, @account.reload.balance
    assert_equal 100, @account.valuations.current_anchor.first.entry.amount
    assert_equal 300, @account.balances.find_by!(date: "2026-06-04").balance
    assert_equal 0, @account.balances.find_by!(date: "2026-06-05").balance
    assert_equal Money.new(160, "BRL"), @account.projected_balance_money
  end

  # Later reads start after the day Pluggy dates it on, so they do not bring
  # it again, while Pluggy's balance still counts it.
  test "an installment booked ahead stays out of the balance when a later read does not bring it" do
    july = row("july", 5, "2026-07-01", billId: "jul")
    sync 130, row("open-bill", 100, "2026-06-10"), july,
         row("old-installment", 25, "2026-03-22", installmentNumber: 5, purchaseDate: "2026-03-20", billId: "jul")
    assert_equal Date.new(2026, 7, 20), @account.entries.find_by!(external_id: "old-installment").date

    [ [ july ], [] ].each do |later_read|
      sync 130, *later_read

      assert_equal 100, @account.reload.balance
      assert_equal Money.new(130, "BRL"), @account.projected_balance_money
    end
  end

  # An installment paid early is dated inside the bill it was charged on. Once
  # the read starts after that bill's first purchase, the bill looks shorter.
  test "an installment stays on the day it was booked when a later read cuts its bill" do
    early = row("early", 30, "2026-05-03", installmentNumber: 10, purchaseDate: "2025-12-01", billId: "may")
    later = row("later", 80, "2026-05-20", billId: "may")
    sync 0, row("first", 50, "2026-04-29", billId: "may"), early, later

    sync 0, early, later

    assert_equal Date.new(2026, 5, 3), @account.entries.find_by!(external_id: "early").date
  end

  test "installments a bank reports as pending, with no bill yet, are booked ahead like the others" do
    Setting.stubs(:syncs_include_pending).returns(false)
    sync 300, row("first", 100, "2026-06-10", installmentNumber: 1, totalInstallments: 3),
         *[ "2026-07-10", "2026-08-10" ].each_with_index.map { |date, i| row("later-#{i}", 100, date, status: "PENDING", installmentNumber: i + 2, totalInstallments: 3) }

    assert_equal 100, @account.reload.balance
    assert_equal Money.new(300, "BRL"), @account.projected_balance_money
  end

  # The entry of the old id stays, since the user worked on it, and the new
  # row has another name.
  test "an installment Pluggy stopped reporting no longer lowers the balance" do
    open_bill = row("open-bill", 100, "2026-06-10")
    sync 150, open_bill, row("july", 50, "2026-07-10")
    @account.entries.find_by!(external_id: "july").update!(notes: "Presente")

    sync 150, open_bill, row("july-new-id", 50, "2026-07-10")

    assert @account.entries.exists?(external_id: "july")
    assert_equal 100, @account.balance
  end

  test "an authorization dated ahead stays in the balance, as it stays out of the projection" do
    Setting.stubs(:syncs_include_pending).returns(true)
    sync 100, row("authorization", 40, "2026-06-20", status: "PENDING")

    assert_equal 100, @account.reload.balance
    assert_equal Money.new(100, "BRL"), @account.projected_balance_money
  end

  test "a card that was not read keeps its balance" do
    sync 100
    @pluggy_account.update!(current_balance: 900, raw_transactions_payload: nil)
    PluggyAccount::Processor.new(@pluggy_account).process

    assert_equal 100, @account.reload.balance
  end

  test "a card with a row that could not be booked keeps its balance" do
    sync 100
    @pluggy_account.update!(current_balance: 150, raw_transactions_payload: [ row("july", 50, "2026-07-10") ])
    Account::ProviderImportAdapter.any_instance.stubs(:import_transaction).raises(ActiveRecord::RecordInvalid)
    PluggyAccount::Processor.new(@pluggy_account).process

    assert_equal 100, @account.reload.balance
  end

  test "on a bank account, rows dated ahead stay in the balance and old pending ones are not excluded" do
    Setting.stubs(:syncs_include_pending).returns(true)
    bank = create_pluggy_account(pluggy_item: @pluggy_account.pluggy_item, account_id: "bank", current_balance: 500,
                                 raw_transactions_payload: [ row("ahead", -50, "2026-07-10"), row("old", -20, "2026-04-10", status: "PENDING") ])
    account = link_pluggy_account(bank)

    PluggyAccount::Processor.new(bank).process

    assert_equal 500, account.reload.balance
    assert_not account.entries.find_by!(external_id: "old").excluded?
  end

  test "an authorization that never posts is excluded, and comes back if it posts" do
    Setting.stubs(:syncs_include_pending).returns(true)
    authorization = row("authorization", 40, "2026-06-10", status: "PENDING")
    sync 40, authorization
    entry = @account.entries.find_by!(external_id: "authorization")
    assert_not entry.excluded?

    # Its bill may still be open.
    travel 38.days
    sync 40, authorization
    assert_not entry.reload.excluded?

    travel 10.days
    sync 40, authorization
    assert_predicate entry.reload, :excluded?

    sync 40, authorization.merge(status: "POSTED")
    assert_not entry.reload.excluded?
  end

  private

    def sync(balance, *rows)
      @pluggy_account.update!(current_balance: balance, raw_transactions_payload: rows, transactions_window_start: 60.days.ago.to_date)
      assert_equal({ success: true }, PluggyAccount::Processor.new(PluggyAccount.find(@pluggy_account.id)).process)
      @account = Account.find(@account.id)
    end

    def row(id, amount, date, status: "POSTED", **card)
      { id: id, amount: amount, date: date, currencyCode: "BRL", status: status, description: id, creditCardMetadata: card.presence }.compact
    end
end
