require "test_helper"

class Entry::ReviewableTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @card = accounts(:credit_card)
  end

  test "a new transaction waits for review" do
    entry = create_transaction

    assert_not entry.reviewed?
    assert entry.awaiting_review?
    assert_includes Entry.awaiting_review, entry
  end

  test "the queue leaves out future-dated, excluded and split parent rows" do
    future = create_transaction(date: 1.month.from_now.to_date)
    excluded = create_transaction(excluded: true)
    parent = create_transaction(amount: 100)
    parent.split!([ { name: "A", amount: 60 }, { name: "B", amount: 40 } ])

    queue = Entry.awaiting_review
    assert_not_includes queue, future
    assert_not_includes queue, excluded
    assert_not_includes queue, parent
    assert_equal 2, queue.where(parent_entry_id: parent.id).count
  end

  test "reviewing an installment reviews the whole purchase" do
    first = create_transaction(account: @card, name: "Loja 1/3", amount: 50, date: Date.current)
    second = create_transaction(account: @card, name: "Loja 2/3", amount: 50, date: 1.month.from_now.to_date)
    third = create_transaction(account: @card, name: "Loja 3/3", amount: 50, date: 2.months.from_now.to_date)
    other_amount = create_transaction(account: @card, name: "Loja 1/3", amount: 70, date: Date.current - 1)
    other_store = create_transaction(account: @card, name: "Outra loja 2/3", amount: 50, date: Date.current)

    first.mark_reviewed!

    assert [ first, second, third ].all? { |e| e.reload.reviewed? }
    assert_not other_amount.reload.reviewed?
    assert_not other_store.reload.reviewed?
  end

  test "an installment arriving after its purchase was reviewed is born reviewed" do
    first = create_transaction(account: @card, name: "Curso 1/2", amount: 30)
    first.mark_reviewed!

    later = create_transaction(account: @card, name: "Curso 2/2", amount: 30, date: 1.month.from_now.to_date)

    assert later.reviewed?
  end

  test "names with regex characters still find their siblings" do
    first = create_transaction(account: @card, name: "Loja (Centro) * 1/2", amount: 10)
    second = create_transaction(account: @card, name: "Loja (Centro) * 2/2", amount: 10, date: 1.month.from_now.to_date)

    first.mark_reviewed!

    assert second.reload.reviewed?
  end

  test "reviewing one leg of a transfer reviews the other" do
    outflow = entries(:transfer_out)
    inflow = entries(:transfer_in)
    Entry.where(id: [ outflow.id, inflow.id ]).update_all(reviewed_at: nil)

    outflow.mark_reviewed!

    assert inflow.reload.reviewed?
  end

  test "reviewing redoes the transactions summary's cached totals under a review filter" do
    family = families(:dylan_family)
    entry = create_transaction(amount: -50)
    with_cache = ActiveSupport::Cache::MemoryStore.new
    Rails.stubs(:cache).returns(with_cache)
    income = -> { Transaction::Search.new(family, filters: { "review_status" => [ "awaiting" ] }).totals.income_money }

    before = income.call
    travel 1.second
    entry.mark_reviewed!
    assert_equal before - Money.new(50, family.currency), income.call
    travel 1.second
    entry.mark_unreviewed!
    assert_equal before, income.call
  end

  test "the queue counts a transfer awaiting review on both legs once, as the list shows it" do
    outflow = entries(:transfer_out)
    inflow = entries(:transfer_in)
    Entry.awaiting_review.update_all(reviewed_at: Time.current)
    Entry.where(id: [ outflow.id, inflow.id ]).update_all(reviewed_at: nil)
    create_transaction

    assert_equal 3, Entry.awaiting_review.count
    assert_equal 2, Entry.awaiting_review_count

    Entry.where(id: inflow.id).update_all(reviewed_at: Time.current)
    assert_equal 2, Entry.awaiting_review_count, "a leg already reviewed leaves the other on its own"
  end

  test "marking unreviewed puts the row and its companions back" do
    first = create_transaction(account: @card, name: "Loja 1/2", amount: 50)
    second = create_transaction(account: @card, name: "Loja 2/2", amount: 50, date: 1.month.from_now.to_date)
    first.mark_reviewed!

    first.mark_unreviewed!

    assert_not first.reviewed?
    assert_not second.reload.reviewed?
  end

  test "mark_reviewed! keeps the record's saved changes" do
    entry = create_transaction
    entry.update!(notes: "conferido")

    entry.mark_reviewed!

    assert entry.reviewed?
    assert entry.saved_change_to_notes?
  end

  test "split parts take the parent's review state" do
    parent = create_transaction(amount: 100)
    parent.mark_reviewed!

    children = parent.split!([ { name: "A", amount: 60 }, { name: "B", amount: 40 } ])

    assert children.all?(&:reviewed?)
  end
end
