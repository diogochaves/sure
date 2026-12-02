# The family's rule for sharing out extra income: which goals are topped up
# first, in what order, and what percent of the rest each goal gets.
class Goals::DistributionsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_goals

  def edit
    @breadcrumbs = plan_breadcrumb_prefix + [ [ t("goals.index.title"), goals_path ], [ t(".title"), nil ] ]
  end

  def update
    rules = rule_params
    total = rules.values.sum { |r| r[:extra_share_percent].to_d }

    if total > 100
      @error = t(".over_hundred", total: helpers.number_with_precision(total, precision: 2, strip_insignificant_zeros: true))
      apply_rules(rules)
      return render :edit, status: :unprocessable_entity
    end

    Goal.transaction do
      apply_rules(rules)
      @goals.each(&:save!)
    end

    redirect_to goals_path, notice: t(".success")
  rescue ActiveRecord::RecordInvalid => e
    @error = e.record.errors.full_messages.to_sentence
    render :edit, status: :unprocessable_entity
  end

  private
    def set_goals
      @goals = Current.family.goals.where(state: "active").alphabetically.to_a
    end

    def rule_params
      raw = params.fetch(:goals, {}).permit(@goals.to_h { |g| [ g.id, %i[extra_refill_position extra_share_percent] ] })
      @goals.to_h do |goal|
        values = raw[goal.id] || {}
        [ goal.id, {
          extra_refill_position: values[:extra_refill_position].presence&.to_i,
          extra_share_percent: values[:extra_share_percent].presence&.to_d&.then { |v| v.zero? ? nil : v }
        } ]
      end
    end

    def apply_rules(rules)
      @goals.each { |goal| goal.assign_attributes(rules[goal.id]) }
    end
end
