require "test_helper"

class Budget::ReadyToAssignTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @food = category("Food")
    @fun = category("Fun")
  end

  test "with no goals, cash less what the categories still hold" do
    cash = depository(5_000)
    budget = bootstrap
    allocate(budget, @food, 1_000)
    spend(cash, @food, 300)

    ready = reloaded(budget).ready_to_assign

    assert_equal 5_000, ready.cash
    assert_equal 0, ready.earmarked_for_goals
    assert_equal 700, ready.held_by_categories
    assert_equal 4_300, ready.amount
    assert_equal 0, ready.to_invest
    assert_not ready.overassigned?
  end

  test "subtracts goal earmarks on cash accounts and reports them as to invest" do
    cash = depository(5_000)
    goal_on(cash, earmark: 2_000)
    goal_on(investment(9_000), earmark: 5_000)
    budget = bootstrap
    allocate(budget, @food, 700)

    ready = reloaded(budget).ready_to_assign

    assert_equal 2_000, ready.earmarked_for_goals, "an earmark on an investment account is already invested"
    assert_equal 2_000, ready.to_invest
    assert_equal 2_300, ready.amount
  end

  test "an earmark on a yield-bearing account is not money to invest" do
    cash = depository(5_000, yield_bearing: true)
    goal_on(cash, earmark: 2_000)
    budget = bootstrap

    ready = reloaded(budget).ready_to_assign

    assert_equal 5_000, ready.cash
    assert_equal 2_000, ready.earmarked_for_goals, "the money is still earmarked"
    assert_equal 3_000, ready.amount
    assert_equal 0, ready.to_invest
  end

  test "only earmarks on accounts that earn nothing count toward to invest" do
    plain = depository(3_000)
    yielding = depository(4_000, yield_bearing: true)
    @family.goals.create!(name: "Trip", target_amount: 10_000, currency: @family.currency) do |goal|
      goal.goal_accounts.build(account: plain, allocated_amount: 1_000)
      goal.goal_accounts.build(account: yielding, allocated_amount: 1_500)
    end
    goal_on(yielding, earmark: 500)
    budget = bootstrap

    ready = reloaded(budget).ready_to_assign

    assert_equal 7_000, ready.cash
    assert_equal 3_000, ready.earmarked_for_goals
    assert_equal 4_000, ready.amount
    assert_equal 1_000, ready.to_invest
    assert_equal Money.new(1_000, budget.currency), ready.to_invest_money
  end

  test "idle earmarks on a foreign plain account are converted into the budget currency" do
    goal_on(depository(1_000, currency: "EUR"), earmark: 500, currency: "EUR")
    goal_on(depository(1_000, currency: "EUR", yield_bearing: true), earmark: 400, currency: "EUR")
    budget = bootstrap
    ExchangeRate.stubs(:find_or_fetch_rate).returns(OpenStruct.new(rate: 1.2))

    ready = reloaded(budget).ready_to_assign

    assert_equal 1_080, ready.earmarked_for_goals
    assert_equal 600, ready.to_invest
  end

  test "an overspent category holds nothing and does not free up another's money" do
    cash = depository(5_000)
    budget = bootstrap
    allocate(budget, @food, 100)
    allocate(budget, @fun, 500)
    spend(cash, @food, 300)

    ready = reloaded(budget).ready_to_assign

    assert_equal 500, ready.held_by_categories
    assert_equal 4_500, ready.amount
  end

  test "rollover still sits in its category" do
    cash = depository(5_000)
    budget = bootstrap
    allocate(budget, @food, 100, rolled_over: 50)
    spend(cash, @food, 20)

    assert_equal 130, reloaded(budget).ready_to_assign.held_by_categories
  end

  test "promising more than the cash there is reads as negative" do
    depository(500)
    budget = bootstrap
    allocate(budget, @food, 1_000)

    ready = reloaded(budget).ready_to_assign

    assert_equal(-500, ready.amount)
    assert ready.overassigned?
  end

  # Housing holds 1,000: 800 ring-fenced for Rent, 200 of its own shared with
  # Utilities, which has no allocation. Rent overspends by 100; that must not
  # eat into the 150 the shared pool still holds.
  test "subcategories with their own allocation are envelopes of their own" do
    cash = depository(5_000)
    housing = category("Housing")
    rent = category("Rent", parent: housing)
    utilities = category("Utilities", parent: housing)
    budget = bootstrap
    allocate(budget, housing, 1_000)
    allocate(budget, rent, 800)
    spend(cash, rent, 900)
    spend(cash, utilities, 50)

    reloaded = reloaded(budget)
    housing_line = reloaded.budget_categories.find { |bc| bc.category_id == housing.id }

    assert_equal 50, housing_line.available_to_spend, "the parent card nets the two"
    assert_equal 150, reloaded.ready_to_assign.held_by_categories
  end

  test "a ring-fenced subcategory's rollover is counted once" do
    depository(5_000)
    housing = category("Housing")
    rent = category("Rent", parent: housing)
    budget = bootstrap
    allocate(budget, housing, 1_000)
    allocate(budget, rent, 800, rolled_over: 40)

    assert_equal 1_040, reloaded(budget).ready_to_assign.held_by_categories
  end

  test "a personal budget sees only its owner's cash and its own categories" do
    @family.update!(personal_budgets: true)
    josh = users(:josh)
    ann = users(:ann)
    depository(3_000, owner: josh)
    depository(9_000, owner: ann)

    josh_budget = bootstrap(user: josh)
    ann_budget = bootstrap(user: ann)
    allocate(josh_budget, @food, 1_000)
    allocate(ann_budget, @food, 4_000)

    ready = Budget.find(josh_budget.id).ready_to_assign

    assert_equal 3_000, ready.cash
    assert_equal 1_000, ready.held_by_categories
    assert_equal 2_000, ready.amount
  end

  test "converts foreign cash and earmarks into the budget currency" do
    depository(1_000)
    eur = depository(1_000, currency: "EUR")
    @family.goals.create!(name: "Trip", target_amount: 1_000, currency: "EUR") do |goal|
      goal.goal_accounts.build(account: eur, allocated_amount: 500)
    end
    budget = bootstrap
    allocate(budget, @food, 300)
    ExchangeRate.stubs(:find_or_fetch_rate).returns(OpenStruct.new(rate: 1.2))

    ready = reloaded(budget).ready_to_assign

    assert_equal 2_200, ready.cash
    assert_equal 600, ready.earmarked_for_goals
    assert_equal 1_300, ready.amount
    assert_equal Money.new(1_300, budget.currency), ready.amount_money
  end

  test "a balance with no rate is left out and named" do
    depository(1_000)
    depository(1_000, currency: "EUR")
    budget = bootstrap
    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)

    ready = reloaded(budget).ready_to_assign

    assert_equal 1_000, ready.amount
    assert_equal [ "EUR" ], ready.missing_cash_currencies.to_a
  end

  test "only months still to be spent take the live figure" do
    assert bootstrap.current_or_future?
    assert Budget.find_or_bootstrap(@family, start_date: 1.month.from_now).current_or_future?
    assert_not Budget.find_or_bootstrap(@family, start_date: 1.month.ago).current_or_future?
  end

  test "a later month's allocations come out of the same pool, viewed from either month" do
    depository(10_000)
    december = bootstrap
    allocate(december, @food, 1_000)
    january = Budget.find_or_bootstrap(@family, start_date: Date.current.next_month.beginning_of_month).tap { |b| b.update!(budgeted_spending: 5_000) }
    allocate(january, @food, 3_000)

    from_december = reloaded(december).ready_to_assign
    from_january = reloaded(january).ready_to_assign

    assert_equal 1_000, from_december.held_by_categories
    assert_equal 3_000, from_december.assigned_to_later_months
    assert_equal 6_000, from_december.amount
    assert_equal from_december.amount, from_january.amount, "one pool, the same figure from every open month"
    assert_equal 1_000, from_january.held_by_categories, "the current month's envelopes, not January's"
  end

  test "a later month's rollover is not counted twice" do
    depository(10_000)
    december = bootstrap
    allocate(december, @food, 1_000)
    january = Budget.find_or_bootstrap(@family, start_date: Date.current.next_month.beginning_of_month).tap { |b| b.update!(budgeted_spending: 5_000) }
    allocate(january, @food, 500, rolled_over: 1_000)

    assert_equal 8_500, reloaded(december).ready_to_assign.amount
  end

  test "next month is covered once it is budgeted and nothing is overassigned" do
    depository(10_000)
    december = bootstrap
    allocate(december, @food, 1_000)
    january = Budget.find_or_bootstrap(@family, start_date: Date.current.next_month.beginning_of_month).tap { |b| b.update!(budgeted_spending: 5_000) }
    allocate(january, @food, 4_000)

    next_month = reloaded(december).ready_to_assign.next_month

    assert next_month.budgeted
    assert_equal january.start_date, next_month.start_date
    assert next_month.covered?

    allocate(january, @food, 12_000)
    short = reloaded(december).ready_to_assign.next_month
    assert_not short.covered?
    assert_equal 3_000, short.gap
  end

  test "before next month is budgeted, this month's plan stands in for it" do
    depository(12_000)
    december = bootstrap
    december.update!(budgeted_spending: 8_000)
    allocate(december, @food, 5_000)

    next_month = reloaded(december).ready_to_assign.next_month

    assert_not next_month.budgeted
    assert_equal 8_000, next_month.needed
    assert_equal 1_000, next_month.gap, "12,000 − 5,000 held leaves 7,000; 8,000 needed"
  end

  test "what the cards owe for counted spending comes out, future installments aside" do
    depository(10_000)
    card = Account.create!(family: @family, accountable: CreditCard.new, name: "Card", currency: @family.currency, balance: 1_500)
    create_transaction(account: card, name: "Laptop 2/3", amount: 300, currency: @family.currency, date: Date.current.next_month)
    budget = bootstrap

    ready = reloaded(budget).ready_to_assign

    assert_equal 1_200, ready.card_payments
    assert_equal 8_800, ready.amount
  end

  test "a card in credit owes nothing" do
    depository(10_000)
    Account.create!(family: @family, accountable: CreditCard.new, name: "Card", currency: @family.currency, balance: -50)

    assert_equal 0, reloaded(bootstrap).ready_to_assign.card_payments
  end

  test "a sinking-fund subcategory given nothing this month still holds what it saved" do
    car = category("Car")
    tax = category("Car tax", parent: car)
    tax.create_target!(amount: 3_000, currency: @family.currency, target_date: Date.current.next_month)
    budget = bootstrap
    allocate(budget, car, 500)
    allocate(budget, tax, 0, rolled_over: 3_000)

    line = reloaded(budget).budget_categories.find_by!(category: tax)

    assert_not line.inherits_parent_budget?
    assert_equal 3_000, line.available_to_spend
  end

  private
    def bootstrap(user: nil)
      Budget.find_or_bootstrap(@family, start_date: Date.current, user: user).tap do |budget|
        budget.update!(budgeted_spending: 10_000) unless budget.initialized?
      end
    end

    def reloaded(budget)
      Budget.find(budget.id)
    end

    def category(name, parent: nil)
      @family.categories.create!(name: name, color: "#6172F3", parent: parent)
    end

    def allocate(budget, category, amount, rolled_over: nil)
      budget.sync_budget_categories
      line = budget.budget_categories.find_by!(category: category)
      attributes = { budgeted_spending: amount }
      attributes.merge!(rollover_enabled: true, rolled_over_amount: rolled_over) if rolled_over
      line.update_columns(attributes)
    end

    def spend(account, category, amount)
      create_transaction(account: account, category: category, amount: amount, currency: account.currency)
    end

    def depository(balance, currency: @family.currency, owner: nil, yield_bearing: false)
      Account.create!(
        family: @family, accountable: Depository.new(yield_bearing: yield_bearing), owner: owner,
        name: "Cash #{SecureRandom.hex(4)}", currency: currency, balance: balance
      )
    end

    def investment(balance)
      Account.create!(
        family: @family, accountable: Investment.new,
        name: "Brokerage #{SecureRandom.hex(4)}", currency: @family.currency, balance: balance
      )
    end

    def goal_on(account, earmark:, currency: @family.currency)
      @family.goals.create!(
        name: "Goal #{SecureRandom.hex(4)}", target_amount: 10_000, currency: currency
      ) { |goal| goal.goal_accounts.build(account: account, allocated_amount: earmark) }
    end
end
