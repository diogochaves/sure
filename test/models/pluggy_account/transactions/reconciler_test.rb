# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

class PluggyAccount::Transactions::ReconcilerTest < ActiveSupport::TestCase
  include PluggyTestHelper

  # A read that starts on November 1.
  setup do
    @pluggy_account = create_pluggy_account(transactions_window_start: Date.new(2026, 11, 1), raw_transactions_payload: [
      { "id" => "current", "date" => "2026-12-07T12:00:00.000Z" }
    ])
    @account = link_pluggy_account(@pluggy_account)
  end

  test "an entry Pluggy stopped reporting is removed and logged" do
    stale = pluggy_entry("stale")
    current = pluggy_entry("current")

    assert_logs("info", 1) { assert_equal 1, reconcile }

    assert_not Entry.exists?(stale.id)
    assert Entry.exists?(current.id)
  end

  test "an entry the read may not have covered is kept" do
    kept = [
      pluggy_entry("before the read", date: "2026-10-31"),
      pluggy_entry("on the first day", date: "2026-11-01"),
      # An installment booked in its bill's month.
      pluggy_entry("moved ahead", date: "2026-12-05", pluggy_date: "2026-07-05"),
      pluggy_entry("of an unknown day", pluggy_date: nil),
      @account.entries.create!(name: "Typed by hand", date: "2026-12-05", amount: 5, currency: "BRL", entryable: Transaction.new)
    ]

    assert_equal 0, reconcile
    assert kept.all? { |entry| Entry.exists?(entry.id) }
  end

  # An installment the bank reports months later comes in the snapshot too.
  test "an old row in the snapshot does not widen what the read covered" do
    @pluggy_account.update!(raw_transactions_payload: [ { "id" => "late", "date" => "2025-06-01T12:00:00.000Z" } ])
    kept = pluggy_entry("from an earlier connection", date: "2026-03-10")

    assert_equal 0, reconcile
    assert Entry.exists?(kept.id)
  end

  test "a read with no rows removes nothing" do
    stale = pluggy_entry("stale")
    [ [], nil ].each do |snapshot|
      @pluggy_account.update!(raw_transactions_payload: snapshot)
      assert_equal 0, reconcile
    end
    assert Entry.exists?(stale.id)
  end

  test "one sync removes a few entries at most, and the next one the rest" do
    7.times { |index| pluggy_entry("stale-#{index}") }

    assert_logs("warn", 1) { assert_equal 5, reconcile }
    assert_equal 2, reconcile
  end

  test "a large account may lose a tenth of its entries in one sync" do
    7.times { |index| pluggy_entry("stale-#{index}") }
    63.times { |index| pluggy_entry("older-#{index}", date: "2026-10-01") }

    assert_equal 7, reconcile
  end

  test "whatever the user did to an entry keeps it, and it is logged" do
    work = {
      "a note" => ->(entry) { entry.update!(notes: "Reembolso") },
      "an edit" => ->(entry) { entry.update!(user_modified: true) },
      "a rename" => ->(entry) { entry.lock_attr!(:name) },
      "a category" => ->(entry) { entry.entryable.update!(category: categories(:food_and_drink)) && entry.entryable.lock_attr!(:category_id) },
      "a tag" => ->(entry) { entry.entryable.tags << tags(:one) },
      "a receipt" => ->(entry) { entry.entryable.attachments.attach(io: file_fixture("profile_image.png").open, filename: "recibo.png", content_type: "image/png") },
      "a statement" => ->(entry) { entry.update_columns(reconciled_at: Time.current) },
      "a cleared mark" => ->(entry) { entry.update!(reconciled_status: :cleared) },
      "a confirmed transfer" => ->(entry) { transfer(entry, "confirmed") }
    }
    entries = work.to_h { |name, action| [ name, pluggy_entry(name).tap(&action) ] }

    assert_logs("warn", work.size) { 2.times { assert_equal 0, reconcile } }
    entries.each { |name, entry| assert Entry.exists?(entry.id), name }
  end

  test "what Sure did to an entry does not keep it" do
    categorized = pluggy_entry("categorized by AI")
    categorized.entryable.enrich_attribute(:category_id, categories(:food_and_drink).id, source: "ai")
    categorized.entryable.lock_attr!(:category_id)
    named = pluggy_entry("merchant by AI")
    named.entryable.enrich_attribute(:merchant_id, merchants(:netflix).id, source: "ai")
    named.entryable.lock_attr!(:merchant_id)
    matched = pluggy_entry("suggested transfer")
    payment = transfer(matched, "pending").outflow_transaction.entry

    assert_equal 3, reconcile
    assert Entry.exists?(payment.id), "the other side of the suggestion stays"
  end

  test "a category the user changed after the AI set it is the user's" do
    entry = pluggy_entry("changed")
    entry.entryable.enrich_attribute(:category_id, categories(:food_and_drink).id, source: "ai")
    entry.entryable.lock_attr!(:category_id)
    entry.entryable.update!(category: categories(:income))

    assert_equal 0, reconcile
  end

  test "an edit saved after the entries were listed is seen" do
    entry = pluggy_entry("stale")
    listed = Entry.find(entry.id)
    Entry.where(id: entry.id).update_all(notes: "Conferido")

    assert_not reconciler.send(:remove, listed)
    assert Entry.exists?(entry.id)
  end

  test "the transfer is locked first, then the transaction and its entry" do
    transfer(pluggy_entry("stale"), "pending")

    locks = []
    record = ->(*, payload) { locks << payload[:sql][/FROM "(\w+)"/, 1] if payload[:sql].include?("FOR UPDATE") }
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { reconcile }

    assert_equal %w[transfers transactions entries], locks.first(3)
  end

  private

    def reconciler
      PluggyAccount::Transactions::Reconciler.new(@pluggy_account)
    end

    def reconcile
      reconciler.reconcile
    end

    def pluggy_entry(external_id, date: "2026-12-05", pluggy_date: date)
      @account.entries.create!(name: external_id, date: date, amount: -50, currency: "BRL", source: "pluggy", external_id: external_id,
                               entryable: Transaction.new(extra: { "pluggy" => { "id" => external_id, "date" => pluggy_date }.compact }))
    end

    def transfer(entry, status)
      other = @account.family.accounts.create!(name: "Conta", balance: 0, currency: "BRL", accountable: Depository.new)
      payment = other.entries.create!(name: "Pagamento", date: entry.date, amount: 50, currency: "BRL", entryable: Transaction.new)
      Transfer.create!(inflow_transaction: entry.entryable, outflow_transaction: payment.entryable, status: status)
    end

    def assert_logs(level, count, &)
      assert_difference(-> { DebugLogEntry.where(provider_key: "pluggy", level: level).count }, count, &)
    end
end
