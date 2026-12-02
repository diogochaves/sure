require "test_helper"

class CategoryTargetTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @category = @family.categories.create!(name: "Car maintenance", color: "#6172F3")
  end

  test "keeps the month of the target date" do
    target = CategoryTarget.new(category: @category, amount: 700, currency: "USD", target_date: "2027-02")
    assert_equal Date.new(2027, 2, 1), target.target_date

    target.target_date = Date.new(2027, 3, 17)
    assert_equal Date.new(2027, 3, 1), target.target_date
  end

  test "a blank repeat means it does not repeat" do
    target = CategoryTarget.new(category: @category, amount: 700, currency: "USD", target_date: "2027-02", repeat_every_months: "")

    assert target.valid?
    assert_not target.repeats?
  end

  test "requires a positive amount and a whole positive interval" do
    target = CategoryTarget.new(category: @category, amount: 0, currency: "USD", target_date: "2027-02", repeat_every_months: 0)

    assert_not target.valid?
    assert target.errors.of_kind?(:amount, :greater_than)
    assert target.errors.of_kind?(:repeat_every_months, :greater_than)
  end

  test "a category has at most one target" do
    @category.create_target!(amount: 700, currency: "USD", target_date: "2027-02")

    assert_raises(ActiveRecord::RecordNotUnique) do
      CategoryTarget.create!(category: @category, amount: 100, currency: "USD", target_date: "2027-05")
    end
  end

  test "a one-off target stays due on its own date" do
    target = target(target_date: "2026-10")

    assert_equal Date.new(2026, 10, 1), target.due_date_for(Date.new(2026, 12, 1))
  end

  test "a repeating target rolls forward to its next occurrence" do
    yearly = target(target_date: "2026-02", repeat_every_months: 12)

    assert_equal Date.new(2026, 2, 1), yearly.due_date_for(Date.new(2026, 1, 1))
    assert_equal Date.new(2026, 2, 1), yearly.due_date_for(Date.new(2026, 2, 1)), "still due in its own month"
    assert_equal Date.new(2027, 2, 1), yearly.due_date_for(Date.new(2026, 3, 1))
    assert_equal Date.new(2029, 2, 1), yearly.due_date_for(Date.new(2028, 11, 1))

    every_five = target(target_date: "2026-01", repeat_every_months: 5)
    assert_equal Date.new(2026, 11, 1), every_five.due_date_for(Date.new(2026, 7, 1))
  end

  test "spreads what is missing over the months left, this one included" do
    progress = progress_for(target(target_date: "2027-02"), month: Date.new(2026, 12, 1))

    assert_equal 3, progress.months_remaining
    assert_equal Money.new(0, "USD"), progress.available
    assert_equal Money.new(233.34, "USD"), progress.needed, "rounded up so the last month is not short"
    assert_equal Money.new(233.34, "USD"), progress.shortfall
    assert_equal :underfunded, progress.status
  end

  test "counts the rollover carried in from earlier months" do
    progress = progress_for(target(target_date: "2027-02"), month: Date.new(2026, 12, 1), rolled_over: 100, budgeted: 200)

    assert_equal Money.new(100, "USD"), progress.available
    assert_equal Money.new(200, "USD"), progress.needed
    assert_equal :covered, progress.status
    assert_not progress.shortfall.positive?
  end

  test "a target due this month asks for everything still missing" do
    progress = progress_for(target(target_date: "2026-12"), month: Date.new(2026, 12, 1), rolled_over: 300, budgeted: 350)

    assert_equal 1, progress.months_remaining
    assert_equal Money.new(400, "USD"), progress.needed
    assert_equal Money.new(50, "USD"), progress.shortfall
    assert_equal :underfunded, progress.status
  end

  test "a one-off target whose month has passed is overdue" do
    progress = progress_for(target(target_date: "2026-10"), month: Date.new(2026, 12, 1), rolled_over: 200)

    assert progress.months_remaining < 1
    assert_equal :overdue, progress.status
    assert_equal Money.new(500, "USD"), progress.needed
  end

  test "a repeating target whose month has passed starts the next cycle" do
    progress = progress_for(target(target_date: "2026-02", repeat_every_months: 12), month: Date.new(2026, 3, 1))

    assert_equal Date.new(2027, 2, 1), progress.due_date
    assert_equal 12, progress.months_remaining
    assert_equal Money.new(58.34, "USD"), progress.needed
    assert_equal :underfunded, progress.status
  end

  test "is funded once the carried-in balance reaches the target" do
    progress = progress_for(target(target_date: "2026-10"), month: Date.new(2026, 12, 1), rolled_over: 700)

    assert_equal :funded, progress.status
    assert_equal Money.new(0, "USD"), progress.needed
    assert_equal Money.new(0, "USD"), progress.shortfall
  end

  test "without rollover the set-aside money does not accumulate" do
    progress = progress_for(target(target_date: "2027-02"), month: Date.new(2026, 12, 1), rolled_over: 100, rollover: false)

    assert_not progress.accumulates?
    assert_equal Money.new(0, "USD"), progress.available, "a month without rollover carries nothing in"
  end

  test "reads what the rollover chain carried into the month" do
    family = families(:empty)
    category = family.categories.create!(name: "IPVA", color: "#6172F3")
    category.create_target!(amount: 600, currency: "USD", target_date: 2.months.from_now.to_date)

    first = Budget.find_or_bootstrap(family, start_date: 1.month.ago)
    first.update!(budgeted_spending: 1_000, expected_income: 1_000)
    first.budget_categories.find_by!(category: category).update!(budgeted_spending: 150, rollover_enabled: true)

    current = Budget.find_or_bootstrap(family, start_date: Date.current)
    current.update!(budgeted_spending: 1_000, expected_income: 1_000)
    current.budget_categories.find_by!(category: category).update!(rollover_enabled: true)
    Budget::RolloverCalculator.new(family: family, user: nil).recompute!

    progress = current.reload.budget_categories.find_by!(category: category).target_progress

    assert_equal Money.new(150, "USD"), progress.available
    assert_equal Money.new(150, "USD"), progress.needed, "450 missing over the 3 months left"
  end

  test "uncategorized never has a target" do
    assert_nil budgets(:one).uncategorized_budget_category.target_progress
  end

  private
    def target(target_date:, repeat_every_months: nil, amount: 700)
      CategoryTarget.new(category: @category, amount: amount, currency: "USD", target_date: target_date, repeat_every_months: repeat_every_months)
    end

    def progress_for(target, month:, rolled_over: nil, budgeted: 0, rollover: true)
      budget = Budget.new(family: @family, start_date: month, end_date: month.end_of_month, currency: "USD")
      budget_category = BudgetCategory.new(
        budget: budget,
        category: @category,
        budgeted_spending: budgeted,
        rolled_over_amount: rolled_over,
        rollover_enabled: rollover,
        currency: "USD"
      )

      target.progress_for(budget_category)
    end

    test "adding a target changes what the rollover calculator fingerprints" do
      family = families(:dylan_family)
      calculator = Budget::RolloverCalculator.new(family: family, user: nil)
      before = calculator.send(:inputs_fingerprint)

      family.categories.create!(name: "Car tax", color: "#4da568")
            .create_target!(amount: 600, currency: "USD", target_date: Date.current.next_month)

      assert_not_equal before, calculator.send(:inputs_fingerprint)
    end
end
