require "test_helper"

class FixedIncomeTaxTest < ActiveSupport::TestCase
  setup do
    @start = Date.new(2026, 1, 1)
  end

  test "income tax steps down at each bracket boundary" do
    { 0 => 22.5, 180 => 22.5, 181 => 20.0, 360 => 20.0, 361 => 17.5, 720 => 17.5, 721 => 15.0, 3_000 => 15.0 }.each do |days, rate|
      assert_equal rate, on_day(days).income_tax_rate, "day #{days}"
    end
  end

  test "names the next lower rate and the first day it applies" do
    assert_equal FixedIncomeTax::Change.new(rate: 20.0, on: @start + 181), on_day(180).next_income_tax_change
    assert_equal FixedIncomeTax::Change.new(rate: 17.5, on: @start + 361), on_day(181).next_income_tax_change
    assert_equal FixedIncomeTax::Change.new(rate: 15.0, on: @start + 721), on_day(720).next_income_tax_change
    assert_nil on_day(721).next_income_tax_change, "15% is the last bracket"
  end

  test "IOF falls over the first 29 days and is gone from day 30" do
    assert_equal 96, on_day(1).iof_rate
    assert_equal 96, on_day(0).iof_rate, "a same-day redemption falls in the first line"
    assert_equal 50, on_day(15).iof_rate
    assert_equal 3, on_day(29).iof_rate
    assert_equal 0, on_day(30).iof_rate
    assert_equal 0, on_day(400).iof_rate
  end

  test "says when IOF stops applying, only while it does" do
    assert_equal @start + 30, on_day(29).iof_free_on
    assert_nil on_day(30).iof_free_on
  end

  test "has no rates without a start date" do
    tax = FixedIncomeTax.new(start_date: nil, today: @start)

    assert_not tax.applies?
    assert_nil tax.income_tax_rate
    assert_nil tax.next_income_tax_change
    assert_nil tax.iof_rate
    assert_nil tax.iof_free_on
  end

  test "an exempt position has no rates" do
    tax = FixedIncomeTax.new(start_date: @start, tax_exempt: true, today: @start + 10)

    assert tax.exempt?
    assert_not tax.applies?
    assert_nil tax.income_tax_rate
    assert_nil tax.next_income_tax_change
    assert_nil tax.iof_rate
  end

  test "a start date ahead of today counts as day zero" do
    assert_equal 0, FixedIncomeTax.new(start_date: @start + 5, today: @start).days_held
  end

  private
    def on_day(days)
      FixedIncomeTax.new(start_date: @start, today: @start + days)
    end
end
