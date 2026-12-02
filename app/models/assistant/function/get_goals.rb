class Assistant::Function::GetGoals < Assistant::Function
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "get_goals"
    end

    def description
      <<~INSTRUCTIONS
        Lists the family's savings goals: target, what is saved, what is left,
        status, and how each linked account backs the goal (a fixed earmark, or
        the whole account when `earmark` is null).

        Also returns the extra income rule: goals with a `refill_position` are
        topped up to their target first, in that order, and what is left is
        split by `share_percent`. `unassigned_percent` stays ready to assign.

        Parameters:
        - `include_closed` (optional): also list completed and archived goals. Default false.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(properties: {
      include_closed: { type: "boolean", description: "Also list completed and archived goals." }
    })
  end

  def call(params = {})
    scope = params["include_closed"] ? family.goals : family.goals.where.not(state: Goal::RELEASED_STATES)
    goals = Goal.prepared_for(family, scope: scope)
    shares = goals.select(&:active?).sum { |g| g.extra_share_percent.to_d }

    {
      goals: goals.map { |goal| goal_payload(goal) },
      extra_income_rule: { unassigned_percent: [ 100 - shares, 0 ].max.to_f }
    }
  end

  private
    def goal_payload(goal)
      {
        id: goal.id,
        name: goal.name,
        state: goal.state,
        kind: goal.kind,
        currency: goal.currency,
        target_amount: amount(goal.target_amount, goal.currency),
        target_date: goal.target_date,
        saved: amount(goal.progress_amount, goal.currency),
        remaining: amount(goal.remaining_amount, goal.currency),
        status: goal.display_status,
        monthly_pace: amount(goal.pace, goal.currency),
        refill_position: goal.extra_refill_position,
        share_percent: goal.extra_share_percent&.to_f,
        accounts: goal.goal_accounts.map do |link|
          {
            name: link.account.name,
            type: link.account.accountable_type,
            currency: link.account.currency,
            earmark: link.allocated_amount && amount(link.allocated_amount, link.account.currency)
          }
        end
      }
    end
end
