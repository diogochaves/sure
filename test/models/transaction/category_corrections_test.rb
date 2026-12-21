require "test_helper"

class Transaction::CategoryCorrectionsTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "Correções", balance: 1000, currency: "USD", accountable: Depository.new)
    @groceries = @family.categories.create!(name: "Groceries")
    @food = @family.categories.create!(name: "Food")
    @rule = @family.rules.create!(name: "Mercados", resource_type: "transaction",
      actions: [ Rule::Action.new(action_type: "set_transaction_category", value: @groceries.id) ])
  end

  test "a category the user changed keeps what was suggested" do
    t = create_transaction(account: @account, name: "PADARIA").transaction
    t.enrich_attribute(:category_id, @groceries.id, source: "rule", metadata: { "rule_id" => @rule.id })
    choose(t, @food)

    c = corrections.sole
    assert c.corrected?
    assert_equal "Food", c.category.name
    assert_equal "rule", c.suggested_source
    assert_equal "Groceries", c.suggested_category
    assert_equal "Mercados", c.suggested_rule
  end

  test "a blank the user filled is a hand choice without suggestion" do
    t = create_transaction(account: @account, name: "PIX FULANO").transaction
    choose(t, @food)

    c = corrections.sole
    assert_not c.corrected?
  end

  test "categories set by an agent or older than since are left out" do
    agent = create_transaction(account: @account, name: "AGENTE").transaction
    agent.enrich_attribute(:category_id, @food.id, source: "agent")
    agent.lock_attr!(:category_id)

    old = create_transaction(account: @account, name: "ANTIGA").transaction
    travel_to(3.days.ago) { choose(old, @food) }

    assert_empty corrections(since: 1.day.ago)
  end

  private
    def choose(transaction, category)
      transaction.update!(category: category)
      transaction.lock_attr!(:category_id)
    end

    def corrections(since: 1.hour.ago)
      Transaction::CategoryCorrections.new(@family, since:).to_a
    end
end
