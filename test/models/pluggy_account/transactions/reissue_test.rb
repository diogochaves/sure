# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

class PluggyAccount::Transactions::ReissueTest < ActiveSupport::TestCase
  include PluggyTestHelper

  setup do
    @pluggy_account = create_pluggy_account
    @account = link_pluggy_account(@pluggy_account)
  end

  # Unlinked and linked to the account the bank came back with, as the guide says.
  test "a bank connected again brings its history under new ids, and nothing is doubled" do
    history = 30.times.map { |n| row("old-#{n}", amount: -(n + 1), date: (Date.new(2026, 1, 10) + n * 10).iso8601, providerId: ("bank-#{n}" if n.even?)) }
    sync(*history)
    @account.entries.find_by!(external_id: "old-1").update!(notes: "Presente")
    older = @account.entries.find_by!(external_id: "old-0").tap { |entry| entry.update!(name: "Aluguel", user_modified: true) }

    connect_again
    # Pluggy no longer has the first five months.
    sync(*history.drop(15).map { |old| old.merge(id: "new-#{old[:id]}") })

    assert_equal 30, @account.entries.count
    assert_equal 15, @account.entries.where("external_id LIKE 'new-%'").count
    assert_equal "Aluguel", older.reload.name
  end

  test "an entry keeps what the user did to it when its transaction gets a new id" do
    sync row("old", description: "PIX MARIA"), row("other", amount: -99)
    entry("old").update!(name: "Faxina", notes: "Dezembro", user_modified: true)

    assert_logs(1) { sync row("new", description: "PIX MARIA"), row("other", amount: -99) }

    assert_equal [ "Faxina", "Dezembro" ], entry("new").values_at(:name, :notes)
    assert_equal 2, @account.entries.count
  end

  test "the bank's own id is followed even when the bank changed the rest" do
    sync row("old", providerId: "bank-1")
    sync row("new", providerId: "bank-1", amount: -12, description: "Outro nome", date: "2026-12-12")

    assert_equal [ 12, "Outro nome" ], entry("new").values_at(:amount, :name)
    assert_equal 1, @account.entries.count
  end

  test "identical purchases are followed when there are as many as before, and left alone otherwise" do
    sync row("a"), row("b")
    sync row("c"), row("d")
    assert_equal %w[c d], @account.entries.pluck(:external_id).sort

    assert_no_changes(-> { [ entry("c").id, entry("d").id ] }) { sync row("c"), row("d"), row("e") }
    assert_equal %w[c d e], @account.entries.pluck(:external_id).sort
  end

  test "installments of one purchase, all dated on it, each keep their own entry" do
    installment = ->(id, number) { row(id, creditCardMetadata: { installmentNumber: number, purchaseDate: "2026-12-10" }, providerId: "purchase-1") }
    @pluggy_account.update!(account_type: "CREDIT")
    sync installment.("a2", 2), installment.("a3", 3)
    entry("a3").update!(notes: "Terceira")

    sync installment.("b4", 4), installment.("b3", 3), installment.("b2", 2)

    assert_equal %w[b2 b3 b4], @account.entries.pluck(:external_id).sort
    assert_equal "Terceira", entry("b3").notes
  end

  test "an entry imported from a file is followed too" do
    imported = @account.entries.create!(name: "Mercado (CSV)", date: "2026-12-10", amount: 10, currency: "BRL", entryable: Transaction.new, import_locked: true)
    sync row("old")

    connect_again
    sync row("new")

    assert_equal [ "new", "Mercado (CSV)" ], imported.reload.values_at(:external_id, :name)
    assert_equal 1, @account.entries.count
  end

  test "amounts in a currency without cents are followed" do
    @account.update!(currency: "JPY")
    @pluggy_account.update!(currency: "JPY")
    sync row("old", amount: -1200, currencyCode: "JPY")
    sync row("new", amount: -1200, currencyCode: "JPY")

    assert_equal %w[new], @account.entries.pluck(:external_id)
  end

  test "a new purchase like one Pluggy still lists, or like one before the days read, is its own" do
    sync row("january", date: "2026-01-10"), row("still-listed")

    sync row("late", date: "2026-01-10"), row("still-listed"), row("twin")

    assert_equal %w[january late still-listed twin], @account.entries.pluck(:external_id).sort
  end

  test "an entry booked before the bank's id was kept is still followed" do
    @account.entries.create!(name: "Compra", date: "2026-12-10", amount: 10, currency: "BRL", source: "pluggy", external_id: "old",
                             entryable: Transaction.new(extra: { "pluggy" => { "id" => "old", "date" => "2026-12-10" } }))
    @pluggy_account.update!(transactions_synced_at: Time.current)

    sync row("new", providerId: "bank-1")

    assert_equal %w[new], @account.entries.pluck(:external_id)
  end

  private

    # As a sync does, once the importer has read the last 60 days.
    def sync(*rows)
      travel_to Time.zone.local(2026, 12, 15, 12) do
        @pluggy_account.update!(raw_transactions_payload: rows, transactions_window_start: 60.days.ago.to_date, transactions_as_of: Time.current)
        assert_equal({ success: true }, PluggyAccount::Processor.new(PluggyAccount.find(@pluggy_account.id)).process)
      end
    end

    def connect_again
      @pluggy_account.account_provider.destroy!
      @pluggy_account = create_pluggy_account(pluggy_item: create_pluggy_item(pluggy_item_id: "item-2"), account_id: "pa-2")
      AccountProvider.create!(account: @account, provider: @pluggy_account)
      @pluggy_account.reload
    end

    def row(id, **attributes)
      { id: id, amount: -10, currencyCode: "BRL", status: "POSTED", date: "2026-12-10", description: "Compra" }.merge(attributes)
    end

    def entry(external_id)
      @account.entries.find_by!(external_id: external_id)
    end

    def assert_logs(count, &)
      assert_difference(-> { DebugLogEntry.where(provider_key: "pluggy", source: "PluggyAccount::Transactions::Reissue").count }, count, &)
    end
end
