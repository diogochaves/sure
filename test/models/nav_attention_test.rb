require "test_helper"

class NavAttentionTest < ActiveSupport::TestCase
  include EntriesTestHelper
  include ActiveJob::TestHelper

  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @series = recurring_transactions(:netflix_subscription)

    @family.recurring_occurrences.destroy_all
    @family.recurring_transactions.suggested.destroy_all
    @family.entries.update_all(reviewed_at: Time.current)
  end

  test "no dot when nothing waits" do
    attention = NavAttention.new(family: @family, user: @user)

    assert_nil attention.transactions
    assert_nil attention.bills
  end

  test "unreviewed transactions light the transactions entry until reviewed" do
    entry = create_transaction(name: "Mercado")
    entry.update_columns(reviewed_at: nil)

    signal = NavAttention.new(family: @family, user: @user).transactions
    assert_equal :warning, signal.tone
    assert_equal({ unreviewed: 1 }, signal.counts)

    entry.mark_reviewed!
    assert_nil NavAttention.new(family: @family, user: @user).transactions
  end

  test "the transactions dot needs the review queue, a preview feature" do
    create_transaction(name: "Mercado").update_columns(reviewed_at: nil)
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    assert_nil NavAttention.new(family: @family, user: @user).transactions
  end

  test "an overdue bill is urgent and leads the counts" do
    travel_to Date.new(2026, 8, 13) do
      create_occurrence(Date.new(2026, 8, 5))
      create_occurrence(Date.new(2026, 8, 12))

      signal = NavAttention.new(family: @family, user: @user).bills

      assert_equal :destructive, signal.tone
      assert_equal [ :overdue_bills, :due_bills ], signal.counts.keys
    end
  end

  test "a bill coming due asks for action only without autopay" do
    travel_to Date.new(2026, 8, 13) do
      create_occurrence(Date.new(2026, 8, 14))

      signal = NavAttention.new(family: @family, user: @user).bills
      assert_equal :warning, signal.tone
      assert_equal({ due_bills: 1 }, signal.counts)

      @series.update!(autopay: true)
      assert_nil NavAttention.new(family: @family, user: @user).bills
    end
  end

  test "a detected bill waiting to be confirmed lights the bills entry" do
    @series.update!(status: "suggested")

    assert_equal({ suggested_bills: 1 }, NavAttention.new(family: @family, user: @user).bills.counts)
  end

  test "no bills dot while recurring detection is off" do
    @series.update!(status: "suggested")
    @family.stubs(:recurring_transactions_disabled?).returns(true)

    assert_nil NavAttention.new(family: @family, user: @user).bills
  end

  test "goals behind pace light the plan entry but not the budgets one" do
    with_memory_cache do
      Goal.stubs(:active_prepared_for).returns([ stub(behind_pace?: true), stub(behind_pace?: false) ])
      NavAttention.new(family: @family, user: @user).refresh_plan!
      attention = NavAttention.new(family: @family, user: @user)

      assert_equal :warning, attention.plan.tone
      assert_equal({ behind_goals: 1 }, attention.plan.counts)
      assert_nil attention.budgets
    end
  end

  test "a budget line over its limit is urgent on both plan entries" do
    with_memory_cache do
      Goal.stubs(:active_prepared_for).returns([])
      over = stub(subcategory?: false, over_budget_with_budget?: true)
      sub_over = stub(subcategory?: true, over_budget_with_budget?: true)
      Budget.stubs(:find_existing).returns(stub(initialized?: true, budget_categories: [ over, sub_over ]))
      NavAttention.new(family: @family, user: @user).refresh_plan!
      attention = NavAttention.new(family: @family, user: @user)

      assert_equal :destructive, attention.plan.tone
      assert_equal({ over_budget: 1 }, attention.budgets.counts)
    end
  end

  # The counts are too slow for a page load: a page reads what the job
  # stored and asks for a refresh, never working them out itself.
  test "the plan dot is read from the job's counts, refreshed when the data moves" do
    with_memory_cache do
      Goal.expects(:active_prepared_for).never
      assert_enqueued_with(job: NavAttentionPlanJob, args: [ { family_id: @family.id, user_id: @user.id } ]) do
        assert_nil NavAttention.new(family: @family, user: @user).plan
      end
    end

    with_memory_cache do
      Goal.stubs(:active_prepared_for).returns([ stub(behind_pace?: true) ])
      NavAttention.new(family: @family, user: @user).refresh_plan!

      assert_no_enqueued_jobs(only: NavAttentionPlanJob) { NavAttention.new(family: @family, user: @user).plan }

      @family.goals.first.touch
      assert_enqueued_jobs(1, only: NavAttentionPlanJob) do
        assert_equal({ behind_goals: 1 }, NavAttention.new(family: @family, user: @user).plan.counts, "keeps the stale dot meanwhile")
      end

      NavAttention.new(family: @family, user: @user).refresh_plan!
      travel NavAttention::PLAN_REFRESH_AFTER + 1.minute do
        assert_enqueued_jobs(1, only: NavAttentionPlanJob) { NavAttention.new(family: @family, user: @user).plan }
      end
    end
  end

  private
    def with_memory_cache
      Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
      yield
    ensure
      Rails.unstub(:cache)
    end

    def create_occurrence(due_on)
      @series.recurring_occurrences.create!(family: @family, original_due_on: due_on, due_on: due_on, currency: "USD")
    end
end
