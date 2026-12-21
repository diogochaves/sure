require "test_helper"

class Goal::ExtraDistributionTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @cash = depository(20_000)
    @brokerage = investment(50_000)
  end

  test "refills goals below target in order, then splits the rest by percent" do
    emergency = goal("Emergency", target: 10_000, on: @brokerage, earmark: 9_000, refill: 1)
    transition = goal("Transition", target: 6_000, on: @cash, earmark: 5_500, refill: 2)
    retirement = goal("Retirement", target: 1_000_000, on: @brokerage, earmark: 20_000, share: 42)
    child = goal("Child", target: 200_000, on: @brokerage, earmark: 10_000, share: 28)
    trips = goal("Trips", target: 50_000, on: @cash, earmark: 0, share: 20)

    distribution = Goal::ExtraDistribution.new(income(11_500))

    assert_equal [ [ emergency, :refill, 1_000 ], [ transition, :refill, 500 ],
                   [ retirement, :share, 4_200 ], [ child, :share, 2_800 ], [ trips, :share, 2_000 ] ],
                 distribution.lines.map { |l| [ l.goal, l.kind, l.amount.to_i ] }
    assert_equal 1_000, distribution.unassigned_amount, "the unassigned 10% stays ready to assign"
  end

  test "a refill smaller than the gap takes everything and leaves nothing to share" do
    goal("Emergency", target: 10_000, on: @brokerage, earmark: 2_000, refill: 1)
    retirement = goal("Retirement", target: 1_000_000, on: @brokerage, earmark: 0, share: 50)

    distribution = Goal::ExtraDistribution.new(income(3_000))

    assert_equal 3_000, distribution.lines.first.amount
    assert_equal 0, distribution.lines.find { |l| l.goal == retirement }.amount
    assert_equal 0, distribution.unassigned_amount
  end

  test "a share goes in full even past the goal's target" do
    small = goal("Small", target: 1_000, on: @cash, earmark: 900, share: 50)

    distribution = Goal::ExtraDistribution.new(income(1_000))

    line = distribution.lines.find { |l| l.goal == small }
    assert_equal [ 500, false ], [ line.amount, line.full ]
    assert_equal 500, distribution.unassigned_amount
  end

  test "a goal holding the whole account gets nothing and says why" do
    whole = @family.goals.create!(name: "Whole", target_amount: 100_000, currency: "USD", extra_share_percent: 50) do |g|
      g.goal_accounts.build(account: @cash, allocated_amount: nil)
    end

    line = Goal::ExtraDistribution.new(income(1_000)).lines.find { |l| l.goal == whole }

    assert_equal 0, line.amount
    assert_equal :whole_account, line.blocked
  end

  test "a goal already at its target shows as full and takes nothing" do
    emergency = goal("Emergency", target: 10_000, on: @brokerage, earmark: 10_000, refill: 1)
    retirement = goal("Retirement", target: 1_000_000, on: @brokerage, earmark: 0, share: 50)

    lines = Goal::ExtraDistribution.new(income(1_000)).lines

    refill = lines.find { |l| l.goal == emergency }
    assert_equal [ :refill, 0, true ], [ refill.kind, refill.amount, refill.full ]
    share = lines.find { |l| l.goal == retirement }
    assert_equal [ 500, false ], [ share.amount, share.full ]
  end

  test "pending income is not distributable" do
    entry = income(1_000)
    entry.entryable.update!(extra: { "plaid" => { "pending" => true } })

    assert_not Goal::ExtraDistribution.distributable?(entry.reload)
  end

  test "paused goals are left out" do
    goal("Paused", target: 10_000, on: @cash, earmark: 0, share: 50).pause!

    distribution = Goal::ExtraDistribution.new(income(1_000))

    assert_empty distribution.lines
    assert_not distribution.any_rule?
  end

  test "apply! earmarks each part on the receiving account and stamps the income" do
    emergency = goal("Emergency", target: 10_000, on: @brokerage, earmark: 9_000, refill: 1)
    transition = goal("Transition", target: 10_000, on: @cash, earmark: 4_000, share: 50)
    entry = income(3_000)

    Goal::ExtraDistribution.new(entry).apply!

    assert_equal 1_000, emergency.goal_accounts.find_by!(account: @cash).allocated_amount, "linked to the cash account"
    assert_equal 9_000, emergency.goal_accounts.find_by!(account: @brokerage).allocated_amount
    assert_equal 5_000, transition.goal_accounts.find_by!(account: @cash).allocated_amount
    stamp = Goal::ExtraDistribution.stamp_for(entry.reload)
    assert_equal 2, stamp["lines"].size
    assert_equal true, stamp["lines"].find { |l| l["goal_id"] == emergency.id }["linked"]
  end

  test "apply! refuses a second run on the same income" do
    goal("Transition", target: 10_000, on: @cash, earmark: 0, share: 50)
    entry = income(1_000)
    Goal::ExtraDistribution.new(entry).apply!

    error = assert_raises(Goal::ExtraDistribution::Refused) { Goal::ExtraDistribution.new(entry.reload).apply! }
    assert_equal :already_distributed, error.reason
  end

  test "apply! refuses an outflow" do
    goal("Transition", target: 10_000, on: @cash, earmark: 0, share: 50)
    outflow = create_transaction(account: @cash, amount: 100, currency: "USD")

    error = assert_raises(Goal::ExtraDistribution::Refused) { Goal::ExtraDistribution.new(outflow).apply! }
    assert_equal :not_distributable, error.reason
  end

  test "undo! gives the earmarks back and drops links it created" do
    emergency = goal("Emergency", target: 10_000, on: @brokerage, earmark: 9_000, refill: 1)
    transition = goal("Transition", target: 10_000, on: @cash, earmark: 4_000, share: 50)
    entry = income(3_000)
    Goal::ExtraDistribution.new(entry).apply!

    Goal::ExtraDistribution.new(entry.reload).undo!

    assert_nil emergency.goal_accounts.find_by(account: @cash)
    assert_equal 4_000, transition.goal_accounts.find_by!(account: @cash).allocated_amount
    assert_nil Goal::ExtraDistribution.stamp_for(entry.reload)
    assert_nil entry.entryable.extra["goal"]
  end

  test "undo! floors an earmark shrunk since at zero" do
    transition = goal("Transition", target: 10_000, on: @cash, earmark: 0, share: 50)
    entry = income(1_000)
    Goal::ExtraDistribution.new(entry).apply!
    transition.goal_accounts.find_by!(account: @cash).update!(allocated_amount: 200)

    Goal::ExtraDistribution.new(entry.reload).undo!

    assert_equal 0, transition.goal_accounts.find_by!(account: @cash).allocated_amount
  end

  test "ready to assign drops by what the goals took" do
    goal("Transition", target: 10_000, on: @cash, earmark: 0, share: 60)
    entry = income(1_000)
    budget = Budget.find_or_bootstrap(@family, start_date: Date.current).tap { |b| b.update!(budgeted_spending: 0) }
    before = Budget.find(budget.id).ready_to_assign.amount

    Goal::ExtraDistribution.new(entry).apply!

    assert_equal before - 600, Budget.find(budget.id).ready_to_assign.amount
  end

  private
    def income(amount)
      create_transaction(account: @cash, amount: -amount, currency: "USD", name: "Profit distribution")
    end

    def goal(name, target:, on:, earmark:, refill: nil, share: nil)
      @family.goals.create!(
        name: name, target_amount: target, currency: "USD",
        extra_refill_position: refill, extra_share_percent: share
      ) { |g| g.goal_accounts.build(account: on, allocated_amount: earmark) }
    end

    def depository(balance)
      Account.create!(family: @family, accountable: Depository.new, name: "Cash #{SecureRandom.hex(4)}", currency: "USD", balance: balance)
    end

    def investment(balance)
      Account.create!(family: @family, accountable: Investment.new, name: "Brokerage #{SecureRandom.hex(4)}", currency: "USD", balance: balance)
    end
end
