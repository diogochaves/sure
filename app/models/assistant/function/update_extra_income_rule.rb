class Assistant::Function::UpdateExtraIncomeRule < Assistant::Function
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "update_extra_income_rule"
    end

    def description
      <<~INSTRUCTIONS
        Changes the rule for sharing out extra income (money beyond the
        month's planned income) among goals. Per goal: `refill_position`
        (topped up to its target first, lowest position first) and/or
        `share_percent` (its percent of what is left after refills). Active
        goals' percentages may add up to at most 100; the rest stays ready
        to assign.

        Only the goals passed change. Pass null to clear a field. Call
        get_goals first for names and the current rule, and confirm the new
        rule with the user before calling.

        Example:

        ```
        update_extra_income_rule({ goals: [
          { goal: "Emergency fund", refill_position: 1, share_percent: null },
          { goal: "Retirement", share_percent: 42 }
        ] })
        ```
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[goals],
      properties: {
        goals: {
          type: "array",
          items: {
            type: "object",
            properties: {
              goal: { type: "string", description: "Goal name (exact, case-insensitive) or id." },
              refill_position: { type: [ "integer", "null" ], minimum: 1, description: "Refill order; null clears it." },
              share_percent: { type: [ "number", "null" ], exclusiveMinimum: 0, maximum: 100, description: "Percent of the rest; null clears it." }
            },
            required: [ "goal" ],
            additionalProperties: false
          }
        }
      }
    )
  end

  def call(params = {})
    changes = Array(params["goals"])
    return error("no_changes", "Pass at least one goal.") if changes.empty?

    goals = changes.map do |change|
      goal = find_goal!(change["goal"])
      goal.extra_refill_position = change["refill_position"] if change.key?("refill_position")
      goal.extra_share_percent = change["share_percent"] if change.key?("share_percent")
      goal
    end

    changed = goals.index_by(&:id)
    total = family.goals.where(state: "active").sum { |g| (changed[g.id] || g).extra_share_percent.to_d }
    return error("over_hundred", "Active goals' percentages would add up to #{total.to_f}%, more than 100%.") if total > 100

    Goal.transaction { goals.each(&:save!) }

    { success: true, goals: goals.map { |g| { name: g.name, refill_position: g.extra_refill_position, share_percent: g.extra_share_percent&.to_f } },
      unassigned_percent: (100 - total).to_f }
  rescue Assistant::Error => e
    error("invalid_params", e.message)
  rescue ActiveRecord::RecordInvalid => e
    error("validation_failed", e.record.errors.full_messages.join("; "))
  end
end
