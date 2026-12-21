# One "learn from my corrections" analysis. Starting it records the window of
# corrections (Transaction::CategoryCorrections) and asks the AI once
# (Ai::Generations::LearnCategories); the answer is stored as proposals the
# user applies or dismisses one by one. Nothing changes until they do.
class CategoryLearning < ApplicationRecord
  include Ai::Requester
  ai_feature :learn_categories

  belongs_to :family
  belongs_to :user

  enum :status, { pending: "pending", complete: "complete", failed: "failed" }

  MAX_CORRECTIONS = 120
  PROPOSAL_STATES = %w[open applied dismissed].freeze

  Error = Class.new(StandardError)

  after_update_commit :broadcast_refresh_later, if: -> { saved_change_to_status? }

  # Starts an analysis of the corrections since the family's last one. Its own
  # transaction, so a run that can't be queued leaves no pending row behind.
  def self.start!(family:, user:)
    transaction do
      learning = create!(family:, user:, corrections_since: family.ai_corrections_analyzed_at,
                         corrections_until: Time.current,
                         corrections_count: Transaction::CategoryCorrections.new(family, since: family.ai_corrections_analyzed_at).to_a.size)
      Ai::GenerationRun.enqueue(:learn_categories, family:, ids: [ learning.id ], id: learning.id)
      learning
    end
  end

  # The analysis the family hasn't finished: still asking the AI, or with
  # proposals nobody decided yet. Starting another would pay for the same
  # corrections again.
  def self.unfinished_for(family)
    family.category_learnings.order(created_at: :desc).limit(5).find { |l| l.pending? || (l.complete? && l.open_proposals?) }
  end

  def open_proposals_count = proposals.count { |p| p["state"] == "open" }

  def self.from_ai_job(window:, family_id:, id:, **)
    window.take_matching { |ids| where(id: ids, family_id:).pending.pluck(:id) }
    find_by!(id:, family_id:)
  end

  def ai_generation
    return unless pending?

    availability = Ai.availability(:learn_categories, family:, user:)
    raise Ai::Error::Unavailable.new(availability.reason) unless availability.available?

    rows = corrections
    raise Error, "No corrections to learn from" if rows.empty?

    Ai::Generations::LearnCategories.new(
      corrections: rows.map { |c| correction_input(c) },
      categories: family.categories.order(:name).pluck(:name),
      rules: rules_input,
      instructions: family.ai_family_instructions.to_s,
      language: family.locale.presence || I18n.default_locale.to_s,
      family:, user:
    )
  end

  def apply_ai(result)
    proposals = Array(result.value["proposals"] || result.value[:proposals]).filter_map { |p| normalize(p) }
    applied = with_lock { pending? && update!(proposals:, status: :complete, error: nil) }
    # Nothing worth proposing: the corrections were still looked at.
    family.update!(ai_corrections_analyzed_at: corrections_until) if applied && proposals.empty?
    applied ? 1 : 0
  end

  def ai_failed(error)
    return if error.is_a?(Ai::Error::Cancelled)

    code = error.is_a?(Ai::Error::Unavailable) ? error.reason.to_s : "generation_failed"
    DebugLogEntry.capture(
      category: "category_learning", level: "error", message: "Category learning failed",
      source: self.class.name, family:, user:,
      metadata: { error_class: error.class.name, error_message: error.message.to_s.truncate(300), learning_id: id }
    )
    with_lock { update!(status: :failed, error: code) if pending? }
  end

  def ai_correlation_id = "category_learning:#{id}"

  def ai_finished(_count) = nil

  def corrections
    Transaction::CategoryCorrections.new(family, since: corrections_since, limit: MAX_CORRECTIONS).to_a
      .select { |c| c.transaction.locked_attributes["category_id"].to_s.then { |at| at.empty? || Time.zone.parse(at) <= corrections_until } }
  end

  def proposal(index)
    proposals.fetch(Integer(index))
  end

  def open_proposals? = proposals.any? { |p| p["state"] == "open" }

  # Applies one proposal: creates and runs the rule, or appends the line to the
  # household instructions. A warning has nothing to apply. When none is left
  # open, the corrections up to this analysis count as learned.
  def apply_proposal!(index)
    p = proposal(index)
    raise Error, "Proposal already decided" unless p["state"] == "open"

    transaction do
      case p["kind"]
      when "new_rule" then create_rule!(p)
      when "instruction" then append_instruction!(p["instruction"])
      end
      decide!(index, "applied")
    end
  end

  def dismiss_proposal!(index)
    raise Error, "Proposal already decided" unless proposal(index)["state"] == "open"

    decide!(index, "dismissed")
  end

  # How many existing transactions a proposed rule would set, for the page.
  def rule_reach(p)
    return 0 if p["match_text"].blank?

    family.transactions.joins(:entry).where("entries.name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(p['match_text'])}%").count
  end

  private
    def correction_input(c)
      entry = c.transaction.entry
      { name: entry.name, amount: entry.amount_money.format, chosen: c.category.name,
        suggested: c.suggested_category,
        suggested_by: c.suggested_rule ? "rule \"#{c.suggested_rule}\"" : c.suggested_source }
    end

    def rules_input
      family.rules.includes(:conditions, :actions).filter_map do |rule|
        action = rule.actions.find { |a| a.action_type == "set_transaction_category" }
        next unless action

        matches = rule.conditions.map { |c| "#{c.condition_type} #{c.operator} \"#{c.value}\"" }.join(" and ")
        { name: rule.name.presence || matches, matches:, category: family.categories.find_by(id: action.value)&.name }
      end
    end

    def normalize(raw)
      p = raw.to_h.stringify_keys
      return unless Ai::Generations::LearnCategories::KINDS.include?(p["kind"])

      case p["kind"]
      when "new_rule"
        return if p["match_text"].blank? || !family.categories.exists?(name: p["category_name"])
      when "instruction"
        return if p["instruction"].blank?
      when "rule_warning"
        return if p["rule_name"].blank?
      end

      p.slice("kind", "match_text", "category_name", "rule_name", "instruction", "reason")
       .transform_values { |v| v.is_a?(String) ? v.strip.first(500) : v }
       .merge("state" => "open")
    end

    def create_rule!(p)
      category = family.categories.find_by!(name: p["category_name"])
      rule = family.rules.create!(
        name: p["rule_name"].presence || p["match_text"], resource_type: "transaction", active: true,
        conditions: [ Rule::Condition.new(condition_type: "transaction_name", operator: "like", value: p["match_text"]) ],
        actions: [ Rule::Action.new(action_type: "set_transaction_category", value: category.id) ]
      )
      rule.apply_later
    end

    def append_instruction!(line)
      text = [ family.ai_family_instructions.to_s.rstrip, "- #{line.strip}" ].reject(&:empty?).join("\n")
      family.update!(ai_family_instructions: text)
    end

    def decide!(index, state)
      list = proposals.map(&:dup)
      list[Integer(index)]["state"] = state
      update!(proposals: list)
      family.update!(ai_corrections_analyzed_at: corrections_until) unless list.any? { |p| p["state"] == "open" }
    end

    def broadcast_refresh_later
      broadcast_refresh_later_to(self)
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { feature: "learn_categories", learning_id: id })
    end
end
