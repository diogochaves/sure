require "test_helper"

class Transaction::CategoryOriginTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "Origem", balance: 1000, currency: "USD", accountable: Depository.new)
    @groceries = @family.categories.create!(name: "Groceries")
    @food = @family.categories.create!(name: "Food")
  end

  test "a rule's category names the rule" do
    entry = create_transaction(account: @account, name: "WHOLE FOODS 123")
    rule = @family.rules.create!(name: "Supermercados", resource_type: "transaction",
      conditions: [ Rule::Condition.new(condition_type: "transaction_name", operator: "like", value: "whole foods") ],
      actions: [ Rule::Action.new(action_type: "set_transaction_category", value: @groceries.id) ])

    rule.apply

    origin = Transaction::CategoryOrigin.for(entry.transaction.reload)
    assert_equal "rule", origin.source
    assert_equal "Supermercados", origin.rule_name
  end

  test "an agent's category is its own source" do
    transaction = create_transaction(account: @account).transaction

    transaction.enrich_attribute(:category_id, @food.id, source: "agent")

    assert_equal "agent", Transaction::CategoryOrigin.for(transaction.reload).source
  end

  test "a category the user changed afterwards has no origin" do
    transaction = create_transaction(account: @account).transaction
    transaction.enrich_attribute(:category_id, @food.id, source: "agent")

    transaction.update!(category: @groceries)

    assert_nil Transaction::CategoryOrigin.for(transaction.reload)
  end

  test "only the newest claim counts" do
    transaction = create_transaction(account: @account).transaction
    transaction.enrich_attribute(:category_id, @groceries.id, source: "rule")
    travel 1.minute do
      transaction.enrich_attribute(:category_id, @food.id, source: "agent")
    end
    transaction.update!(category: @groceries)

    assert_nil Transaction::CategoryOrigin.for(transaction.reload)
  end

  test "a page of transactions is read in a fixed number of queries" do
    transactions = 3.times.map do |i|
      t = create_transaction(account: @account, name: "T#{i}").transaction
      t.enrich_attribute(:category_id, @food.id, source: "bayes")
      t.reload
    end

    queries = 0
    counter = ->(*, payload) { queries += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
      origins = Transaction::CategoryOrigin.for_transactions(transactions)
      assert_equal %w[bayes bayes bayes], origins.values.map(&:source)
    end
    assert_operator queries, :<=, 2
  end
end
