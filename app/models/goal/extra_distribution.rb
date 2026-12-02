# Shares out money that came in beyond the month's planned income (a profit
# distribution, extra work) by the family's fixed rule, and records the result
# as goal earmarks on the account the money landed in.
#
# The rule lives on the goals: goals with an `extra_refill_position` are first
# topped up to their target, in that order; what is left is split by each
# goal's `extra_share_percent`, in full, whether or not the goal has reached
# its target: a share is a standing order, not a top-up. Whatever no goal
# takes (the unassigned percent, a goal that cannot take an earmark here)
# stays in the account as ready to assign.
#
# The earmark is the whole effect: no money moves. Goal money that lands in
# checking shows in the budget as "to invest" until it is moved and the earmark
# moved with it.
#
# The incoming transaction is stamped under `extra["goal"]["extra_distribution"]`
# with what each goal got, so it is distributed once and can be undone.
class Goal::ExtraDistribution
  STAMP_KEY = "extra_distribution".freeze

  class Refused < StandardError
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super(reason.to_s)
    end
  end

  # kind: :refill or :share. blocked: why the goal got nothing it would have
  # (:whole_account, :missing_exchange_rate), nil otherwise. full: a refill goal
  # was already at its target, so it had no room.
  Line = Data.define(:goal, :kind, :amount, :blocked, :full)

  def self.distributable?(entry)
    # Pending income can still change or vanish before it posts.
    entry.entryable.is_a?(Transaction) &&
      !entry.entryable.pending? &&
      entry.amount.negative? &&
      entry.account.accountable_type == "Depository" &&
      !entry.excluded? &&
      !entry.split_parent? &&
      !entry.entryable.transfer?
  end

  def self.stamp_for(entry)
    entry.entryable.extra&.dig("goal", STAMP_KEY)
  end

  attr_reader :entry, :account

  def initialize(entry)
    @entry = entry
    @account = entry.account
  end

  def amount
    @amount ||= (-entry.amount).to_d
  end

  def currency
    account.currency
  end

  def distributed?
    self.class.stamp_for(entry).present?
  end

  def lines
    @lines ||= build_lines
  end

  def assigned_lines
    lines.select { |line| line.amount.positive? }
  end

  def assigned_amount
    assigned_lines.sum(&:amount)
  end

  def unassigned_amount
    amount - assigned_amount
  end

  def any_rule?
    goals.any? { |goal| goal.extra_refill_position.present? || goal.extra_share_percent.present? }
  end

  def apply!
    raise Refused.new(:not_distributable) unless self.class.distributable?(entry)

    txn = entry.entryable
    ActiveRecord::Base.transaction do
      txn.lock!
      raise Refused.new(:already_distributed) if self.class.stamp_for(entry).present?
      raise Refused.new(:nothing_to_assign) if assigned_lines.empty?

      recorded = assigned_lines.map do |line|
        link = line.goal.goal_accounts.find_or_initialize_by(account: account)
        created = link.new_record?
        link.allocated_amount = link.allocated_amount.to_d + line.amount
        link.save!
        { "goal_id" => line.goal.id, "kind" => line.kind.to_s, "amount" => line.amount.to_s("F"), "linked" => created }
      end

      extra = txn.extra || {}
      extra["goal"] = (extra["goal"] || {}).merge(
        STAMP_KEY => { "distributed_at" => Time.current.iso8601, "account_id" => account.id, "lines" => recorded }
      )
      txn.update!(extra: extra)
    end
    self
  end

  # Takes the earmarks back. An earmark the user has since shrunk below what
  # this distribution gave is floored at zero; a link this distribution created
  # goes when it is back to zero.
  def undo!
    txn = entry.entryable
    ActiveRecord::Base.transaction do
      txn.lock!
      stamp = self.class.stamp_for(entry)
      raise Refused.new(:not_distributed) if stamp.blank?

      Array(stamp["lines"]).each do |recorded|
        link = GoalAccount.joins(:goal)
                          .where(goals: { family_id: account.family_id })
                          .find_by(goal_id: recorded["goal_id"], account_id: stamp["account_id"])
        next if link.nil? || link.allocated_amount.nil?

        left = [ link.allocated_amount.to_d - recorded["amount"].to_d, 0 ].max
        if left.zero? && recorded["linked"]
          link.destroy!
        else
          link.update!(allocated_amount: left)
        end
      end

      extra = txn.extra.deep_dup
      extra["goal"].delete(STAMP_KEY)
      extra.delete("goal") if extra["goal"].empty?
      txn.update!(extra: extra)
    end
    self
  end

  private
    def goals
      @goals ||= Goal.prepared_for(account.family, scope: account.family.goals.where(state: "active"))
    end

    def build_lines
      pool = amount
      result = []
      given = Hash.new(0.to_d)

      refill_goals = goals.select { |g| g.extra_refill_position.present? }.sort_by { |g| [ g.extra_refill_position, g.name.downcase ] }
      refill_goals.each do |goal|
        need, blocked = room_for(goal, 0)
        take = blocked ? 0.to_d : [ pool, need ].min
        pool -= take
        given[goal.id] += take
        result << Line.new(goal: goal, kind: :refill, amount: take, blocked: blocked, full: !blocked && need.zero?)
      end

      base = pool
      goals.select { |g| g.extra_share_percent.present? }.sort_by { |g| [ -g.extra_share_percent, g.name.downcase ] }.each do |goal|
        share = (base * goal.extra_share_percent / 100).floor(2)
        blocked = blocked_for(goal)
        take = blocked ? 0.to_d : share
        result << Line.new(goal: goal, kind: :share, amount: take, blocked: blocked, full: false)
      end

      result
    end

    # What a refill goal still needs to reach its target, in the account's
    # currency.
    def room_for(goal, already)
      blocked = blocked_for(goal)
      return [ 0.to_d, blocked ] if blocked

      remaining = goal.convert_money!(goal.remaining_amount_money, to: currency).amount.to_d
      [ [ remaining - already, 0 ].max.floor(2), nil ]
    rescue Money::ConversionError
      [ 0.to_d, :missing_exchange_rate ]
    end

    # A goal that already holds the whole account counts this money already.
    def blocked_for(goal)
      :whole_account if goal.goal_accounts.any? { |ga| ga.account_id == account.id && ga.whole_account? }
    end
end
