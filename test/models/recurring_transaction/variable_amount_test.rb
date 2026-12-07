require "test_helper"

# A bill whose amount follows something outside it (a commission, usage) has
# no band a payment could be checked against: the payment linked for a cycle
# is that cycle's bill.
class RecurringTransaction::VariableAmountTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @family.recurring_transactions.destroy_all
  end

  test "one linked payment settles a variable bill whatever it comes to, at its real amount" do
    series = create_series(amount_strategy: "variable")
    occurrence = first_occurrence(series)
    entry = create_entry(amount: 69.34, date: occurrence.due_on)

    RecurringTransaction::Allocator.new(occurrence).allocate!(entry: entry)

    assert occurrence.reload.paid?
    assert_equal 69.34, occurrence.allocations.sole.allocated_amount.to_f
  end

  test "the same payment leaves a fixed bill open with a remainder" do
    series = create_series(amount_strategy: "fixed")
    occurrence = first_occurrence(series)
    entry = create_entry(amount: 69.34, date: occurrence.due_on)

    RecurringTransaction::Allocator.new(occurrence).allocate!(entry: entry)

    assert occurrence.reload.scheduled?
    assert_equal 74.34, occurrence.remaining_amount.to_f
  end

  test "confirming an off-amount suggestion settles a variable bill" do
    series = create_series(amount_strategy: "variable")
    occurrence = first_occurrence(series)
    create_entry(amount: 69.34, date: occurrence.due_on)
    RecurringTransaction::Matcher.new(@family).run!
    allocation = occurrence.allocations.sole
    assert allocation.allocation_suggested?

    RecurringTransaction::Allocator.new(occurrence).confirm_suggestion!(allocation)

    assert occurrence.reload.paid?
  end

  test "switching a bill to variable settles a cycle already holding a payment, and back reopens it" do
    series = create_series(amount_strategy: "fixed")
    occurrence = first_occurrence(series)
    entry = create_entry(amount: 69.34, date: occurrence.due_on)
    RecurringTransaction::Allocator.new(occurrence).allocate!(entry: entry)
    assert occurrence.reload.scheduled?

    series.update!(amount_varies: true)
    assert occurrence.reload.paid?
    assert_equal "auto", occurrence.closed_source

    series.update!(amount_varies: false)
    assert series.reload.amount_fixed?
    assert occurrence.reload.scheduled?
  end

  test "turning the toggle off keeps a strategy other than variable" do
    series = create_series(amount_strategy: "average")

    series.update!(amount_varies: false)

    assert series.reload.amount_average?
  end

  test "a variable bill expects the average paid" do
    series = create_series(amount_strategy: "variable")
    series.update_columns(expected_amount_avg: 120)

    assert_equal 120, first_occurrence(series).resolved_expected_amount.to_f
  end

  private
    def create_series(amount_strategy:)
      due = Date.current - 1
      @family.recurring_transactions.create!(
        name: "STORE PLATFORM",
        account: @account,
        amount: 143.68,
        currency: "USD",
        bill_type: "bill",
        amount_strategy: amount_strategy,
        expected_day_of_month: due.day,
        anchor_date: due,
        last_occurrence_date: due,
        next_expected_date: due,
        status: "active",
        manual: true
      )
    end

    def create_entry(amount:, date:)
      @account.entries.create!(
        date: date, amount: amount, currency: "USD", name: "STORE PLATFORM", entryable: Transaction.new
      )
    end

    def first_occurrence(series)
      series.recurring_occurrences.order(:due_on).first
    end
end
