require "test_helper"

class Budget::AgeOfMoneyTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @cash = Account.create!(family: @family, accountable: Depository.new, name: "Cash", currency: @family.currency, balance: 0)
    @budget = Budget.find_or_bootstrap(@family, start_date: Date.current)
  end

  test "spending takes the oldest money first" do
    income(1_000, 40.days.ago)
    income(1_000, 10.days.ago)
    spend(600, 30.days.ago)   # 10 days old
    spend(600, 5.days.ago)    # 400 from day -40 (35 days) and 200 from day -10 (5 days)

    assert_equal ((10 + (400 * 35 + 200 * 5) / 600.0) / 2).round, age
  end

  test "card spending counts and card payments do not" do
    card = Account.create!(family: @family, accountable: CreditCard.new, name: "Card", currency: @family.currency, balance: 0)
    income(1_000, 20.days.ago)
    create_transaction(account: card, amount: 100, currency: @family.currency, date: 10.days.ago)
    create_transaction(account: @cash, amount: 500, currency: @family.currency, date: 2.days.ago, kind: "cc_payment")

    assert_equal 10, age
  end

  test "spending more than came in is zero days old" do
    income(100, 10.days.ago)
    spend(200, 5.days.ago)

    assert_equal ((100 * 5) / 200.0).round, age
  end

  test "no spending, no age" do
    income(100, 10.days.ago)

    assert_nil age
  end

  private
    def age = Budget::AgeOfMoney.new(Budget.find(@budget.id)).days

    def income(amount, date) = create_transaction(account: @cash, amount: -amount, currency: @family.currency, date: date.to_date)

    def spend(amount, date) = create_transaction(account: @cash, amount: amount, currency: @family.currency, date: date.to_date)
end
