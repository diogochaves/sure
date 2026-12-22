# frozen_string_literal: true

require "test_helper"
require "support/pluggy_test_helper"

class PluggyAccount::Transactions::ProcessorTest < ActiveSupport::TestCase
  include PluggyTestHelper

  setup do
    @pluggy_account = create_pluggy_account
    @account = link_pluggy_account(@pluggy_account)
    Setting.stubs(:syncs_include_pending).returns(true)
  end

  test "a bank account's money out is negative at Pluggy and positive in Sure" do
    import row("out", amount: -42.5), row("in", amount: 100)

    assert_equal 42.5, entry("out").amount
    assert_equal(-100, entry("in").amount)
    assert_equal [ "pluggy", "BRL" ], entry("out").values_at(:source, :currency)
  end

  test "a card's purchase is positive on both sides" do
    use_a_card
    import row("purchase", amount: 75), row("payment", amount: -150)

    assert_equal 75, entry("purchase").amount
    assert_equal(-150, entry("payment").amount)
  end

  test "importing the same rows again updates them, without doubling" do
    import row("tx", amount: -10, status: "PENDING", category: "Food")
    assert_predicate entry("tx").transaction, :pending?

    import row("tx", amount: -12, status: "POSTED")

    assert_equal 12, entry("tx").amount
    assert_not_predicate entry("tx").transaction, :pending?
    assert_not entry("tx").transaction.extra["pluggy"].key?("category"), "a field Pluggy stopped sending is gone"
    assert_equal 1, @account.entries.count
  end

  test "money is rounded to its currency's precision, so it matches what the user typed" do
    typed = @account.entries.create!(name: "Mercado", date: "2026-12-10", amount: 55.90, currency: "BRL", entryable: Transaction.new)

    import row("tx", amount: -55.900000000001)

    assert_equal "tx", typed.reload.external_id
    assert_equal 1, @account.entries.count
  end

  test "a currency Sure does not know is booked in the account's, and reported" do
    result = import row("known", currencyCode: " usd "), row("unknown", currencyCode: "XXZ"), row("none", currencyCode: nil)

    assert_equal %w[USD BRL BRL], %w[known unknown none].map { |id| entry(id).currency }
    assert_equal %w[unknown], result[:unknown_currency_ids]
  end

  test "an entry the user imported or edited is linked, left as it was, and known by its transaction" do
    kept = @account.entries.create!(name: "Mercado (CSV)", date: "2026-12-10", amount: 10, currency: "BRL", entryable: Transaction.new, import_locked: true)

    import row("tx", status: "PENDING")

    assert_equal [ "Mercado (CSV)", "tx" ], kept.reload.values_at(:name, :external_id)
    assert_equal({ "id" => "tx", "account_id" => "pa-1" }, kept.transaction.extra["pluggy"].slice("id", "account_id"))
    assert_not_predicate kept.transaction, :pending?
  end

  test "a row takes over the entry typed ahead for it" do
    scheduled = @account.entries.create!(name: "Aluguel", date: "2026-12-10", amount: 1500, currency: "BRL",
                                         entryable: Transaction.new, created_at: Time.zone.local(2026, 12, 1))

    import row("rent", amount: -1500, date: "2026-12-11T12:00:00.000Z")

    assert_equal [ "rent", Date.new(2026, 12, 11) ], scheduled.reload.values_at(:external_id, :date)
    assert_equal 1, @account.entries.count
  end

  test "a posted row does not take over another purchase's pending entry of the same amount" do
    pending = row("auth-a", amount: -80, status: "PENDING", date: "2026-12-08T12:00:00.000Z")
    import pending
    import pending, row("post-b", amount: -80)

    assert_equal 2, @account.entries.count
    assert_predicate entry("auth-a").transaction, :pending?
  end

  test "pending rows follow the instance's setting, which PLUGGY_INCLUDE_PENDING overrides" do
    rows = [ row("posted"), row("pending", status: "PENDING") ]
    { [ true, nil ] => 2, [ false, nil ] => 1, [ false, true ] => 2, [ true, false ] => 1 }.each do |(setting, override), count|
      Setting.stubs(:syncs_include_pending).returns(setting)
      Rails.configuration.x.pluggy.stubs(:include_pending).returns(override)

      assert_equal count, import(*rows)[:imported], [ setting, override ].inspect
    end
  end

  test "a row is read on the family's day, and a date with no time as written" do
    Time.use_zone("America/Sao_Paulo") do
      {
        "2026-12-06T03:00:00.000Z" => "2026-12-06",
        "2026-12-06T02:59:59.999Z" => "2026-12-05",
        "2026-12-06T00:00:00.001Z" => "2026-12-06",
        "2026-12-06" => "2026-12-06"
      }.each_with_index do |(sent, booked), index|
        import row("tx-#{index}", date: sent)
        assert_equal Date.parse(booked), entry("tx-#{index}").date, sent
      end
    end
  end

  test "the name joins the merchant to the bank's description when they differ" do
    {
      { description: "PAGO NETFLIX SERV", merchant: { name: "Netflix" } } => "Netflix - PAGO NETFLIX SERV",
      { description: "NETFLIX", merchant: { name: "Netflix" } } => "NETFLIX",
      { description: "", merchant: { name: "Padaria" } } => "Padaria",
      { description: "PIX ENVIADO" } => "PIX ENVIADO",
      { description: "" } => I18n.t("pluggy_items.transaction_default_name")
    }.each_with_index do |(attributes, name), index|
      import row("tx-#{index}", **attributes)
      assert_equal name, entry("tx-#{index}").name
    end
  end

  test "a foreign purchase is booked at what the account was charged, and keeps the original amount" do
    use_a_card
    import row("usd", amount: 1.004999, amountInAccountCurrency: 5.9549999, currencyCode: "USD"), row("brl", amount: 20)

    assert_equal [ BigDecimal("5.95"), "BRL" ], entry("usd").values_at(:amount, :currency)
    assert_equal({ "fx_from" => "USD", "fx_amount" => "1.0" }, entry("usd").transaction.extra["pluggy"].slice("fx_from", "fx_amount"))
    assert_not entry("brl").transaction.extra["pluggy"].key?("fx_from")
  end

  test "a foreign purchase Pluggy has not converted stays in its own currency" do
    use_a_card
    import row("usd", amount: 3, currencyCode: "USD")

    assert_equal [ 3, "USD" ], entry("usd").values_at(:amount, :currency)
  end

  test "money moved between the holder's accounts or into investments is not spending or income" do
    {
      "04020000" => "funds_movement", # Same person transfer - PIX
      "04010000" => "standard",       # Same person transfer - cash
      "03010000" => "funds_movement", # Automatic investment
      "03060000" => "standard",       # Interest and dividends
      "05100000" => "standard",       # Credit card payment
      "11010000" => "standard",       # Eating out
      nil => "standard"
    }.each do |category, kind|
      import row("tx-#{category}", categoryId: category)
      assert_equal kind, entry("tx-#{category}").transaction.kind, category.inspect
    end
  end

  test "a movement Pluggy moves to another category counts again" do
    import row("tx", categoryId: "04020000"), row("by-hand")
    entry("by-hand").transaction.update!(kind: "funds_movement")

    import row("tx", categoryId: "11010000"), row("by-hand")

    assert_equal %w[standard funds_movement], %w[tx by-hand].map { |id| entry(id).transaction.kind }
  end

  test "a purchase in a currency Sure does not know is booked at what the account was charged" do
    use_a_card
    import row("odd", amount: 3, amountInAccountCurrency: 15.5, currencyCode: "XXZ")

    assert_equal [ BigDecimal("15.5"), "BRL" ], entry("odd").values_at(:amount, :currency)
  end

  test "a confirmed transfer and an edited entry keep their own kind" do
    movement = { categoryId: "03010000" }
    import row("edited"), row("sent", amount: -30)
    entry("edited").update!(user_modified: true)
    broker = @account.family.accounts.create!(name: "Corretora", balance: 0, currency: "BRL", accountable: Investment.new)
    received = broker.entries.create!(name: "Aplicação", date: "2026-12-10", amount: -30, currency: "BRL", entryable: Transaction.new)
    entry("sent").transaction.update!(kind: "investment_contribution")
    Transfer.create!(outflow_transaction: entry("sent").transaction, inflow_transaction: received.transaction, status: "confirmed")

    import row("edited", **movement), row("sent", amount: -30, **movement)

    assert_equal %w[standard investment_contribution], [ entry("edited"), entry("sent") ].map { |entry| entry.transaction.kind }
  end

  test "a row whose type disagrees with its sign is told apart, on a bank account and on a card" do
    rows = [ row("in", amount: 10, type: "CREDIT"), row("out", amount: -10, type: "DEBIT"), row("odd", amount: 10, type: "DEBIT"), row("untyped") ]
    assert_equal [ "odd" ], import(*rows)[:sign_mismatch_ids]

    use_a_card
    assert_equal [ "in", "out" ], import(*rows)[:sign_mismatch_ids]
  end

  test "a card purchase already on a bill is not pending, and a bare authorization is" do
    use_a_card
    import row("on-bill", status: "PENDING", creditCardMetadata: { billPostDate: "2026-12-03" }), row("authorization", status: "PENDING", date: 2.days.ago.iso8601)

    assert_not_predicate entry("on-bill").transaction, :pending?
    assert_predicate entry("authorization").transaction, :pending?
  end

  test "an authorization left pending long ago is not booked on a card, and is on a bank account" do
    old = [ row("old", status: "PENDING", date: 46.days.ago.iso8601), row("old-on-bill", status: "PENDING", date: 46.days.ago.iso8601, creditCardMetadata: { billPostDate: "2026-12-03" }) ]
    use_a_card
    import(*old)
    assert_equal [ "old-on-bill" ], @account.entries.pluck(:external_id)

    @pluggy_account.update!(account_type: "BANK")
    import(*old)
    assert_equal 2, @account.entries.count
  end

  test "a row that can never be booked is skipped without failing the account" do
    result = import row("ok"), row("no-amount", amount: nil), row("no-date", date: nil), row(nil)

    assert result[:success]
    assert_equal [ 1, [ "no-amount", "no-date", nil ] ], result.values_at(:imported, :skipped_ids)
  end

  test "a row that raises fails the account, and the others are booked" do
    Account::ProviderImportAdapter.any_instance.stubs(:import_transaction).raises(ActiveRecord::RecordInvalid).then
                                    .returns(Entry.new(entryable: Transaction.new(extra: { "pluggy" => {} })))

    result = import row("bad"), row("good")

    assert_not result[:success]
    assert_equal [ 1, "bad" ], [ result[:imported], result[:errors].sole[:transaction_id] ]
  end

  test "an account with no snapshot books nothing" do
    @pluggy_account.update!(raw_transactions_payload: nil)

    assert_equal 0, PluggyAccount::Transactions::Processor.new(@pluggy_account).process[:total]
  end

  private

    def use_a_card
      @pluggy_account.update!(account_type: "CREDIT")
    end

    def import(*rows)
      @pluggy_account.update!(raw_transactions_payload: rows)
      PluggyAccount::Transactions::Processor.new(@pluggy_account).process
    end

    def row(id, **attributes)
      { id: id, amount: -10, currencyCode: "BRL", status: "POSTED", date: "2026-12-10T12:00:00.000Z", description: "Compra" }.merge(attributes)
    end

    def entry(external_id)
      @account.entries.find_by!(external_id: external_id)
    end
end
