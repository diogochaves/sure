require "test_helper"

class UpcomingInstallmentsTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @card = Account.create!(family: @family, accountable: CreditCard.new, name: "Card", currency: "USD", balance: 0)
    @today = Date.new(2026, 12, 2)
  end

  test "groups future installments by purchase with what is left" do
    3.upto(5) { |n| installment("Laptop", n, 10, 300, months: n - 2) }
    installment("Shoes", 2, 2, 100, months: 1)

    inst = upcoming

    assert_equal 1_000, inst.total
    laptop = inst.purchases.first
    assert_equal [ "Laptop", 3, 10, 300, 900 ], [ laptop.name, laptop.remaining_count, laptop.total_count, laptop.installment_amount, laptop.remaining_amount ]
    assert_equal Date.new(2027, 3, 15), laptop.last_due_on
    assert_equal 2.0, laptop.average_months_ahead
    assert_equal 0.02, laptop.breakeven_discount, "1% a month × 2 months ahead"
    assert_equal [ [ Date.new(2027, 1, 1), 400 ], [ Date.new(2027, 2, 1), 300 ], [ Date.new(2027, 3, 1), 300 ] ], inst.by_month
  end

  test "leaves out this month's bill, plain purchases, outflows from other accounts and refunds" do
    installment("This bill", 1, 3, 50, months: 0)
    create_transaction(account: @card, name: "No suffix", amount: 80, currency: "USD", date: @today.next_month)
    create_transaction(account: @card, name: "Refund 2/3", amount: -80, currency: "USD", date: @today.next_month)
    cash = Account.create!(family: @family, accountable: Depository.new, name: "Cash", currency: "USD", balance: 0)
    create_transaction(account: cash, name: "Loan 2/12", amount: 80, currency: "USD", date: @today.next_month)

    assert_not upcoming.any?
  end

  test "the same name with another amount is another purchase" do
    installment("Store", 2, 3, 100, months: 1)
    installment("Store", 2, 3, 40, months: 1)

    assert_equal 2, upcoming.purchases.size
  end

  test "breakeven follows the yield given" do
    installment("Laptop", 2, 3, 100, months: 3)

    assert_equal 0.024, upcoming(monthly_yield: 0.008).purchases.first.breakeven_discount
  end

  test "only accounts it is given" do
    installment("Laptop", 2, 3, 100, months: 1)

    assert_not UpcomingInstallments.new(accounts: Account.none, currency: "USD", as_of: @today).any?
  end

  private
    def upcoming(monthly_yield: 0.01)
      UpcomingInstallments.new(accounts: @family.accounts, currency: "USD", as_of: @today, monthly_yield: monthly_yield)
    end

    def installment(name, number, total, amount, months:)
      create_transaction(account: @card, name: "#{name} #{number}/#{total}", amount: amount, currency: "USD",
                         date: (@today + months.months).change(day: 15))
    end
end
