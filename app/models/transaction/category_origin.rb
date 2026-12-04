# Who set a transaction's current category, when something other than the
# user did: a rule (and which one), the AI, the local Bayes classifier, the
# similar-transaction matcher, or an agent working through the console (the
# Prumo routine, source "agent"). Read from the category_id enrichments; a
# category the user picked logs none, so it has no origin.
#
# Unlike CategoryProvenance (AI and Bayes, current or history, for the
# drawer's "automatic categorization" box), this answers one question for the
# review queue: was the category in place set by the user or by automation?
class Transaction::CategoryOrigin
  SOURCES = %w[rule ai bayes similar agent].freeze

  attr_reader :source, :rule_name, :recorded_at

  # { transaction_id => CategoryOrigin } for the transactions whose current
  # category came from automation, in three queries whatever the page size.
  def self.for_transactions(transactions)
    by_id = transactions.index_by(&:id)
    return {} if by_id.empty?

    rows = DataEnrichment.where(enrichable_type: "Transaction", enrichable_id: by_id.keys,
                                attribute_name: "category_id", source: SOURCES)
                         .where("metadata->>'superseded' IS DISTINCT FROM 'true'")
                         .order(updated_at: :desc)
                         .pluck(:enrichable_id, :source, :value, :metadata, :updated_at)

    latest = {}
    # Only the newest claim counts: if it no longer matches, someone (the user)
    # changed the category after it, and older claims are history.
    seen = {}
    rows.each do |id, source, value, metadata, at|
      next if seen[id]

      seen[id] = true
      latest[id] = [ source, metadata, at ] if by_id[id].category_id.present? && value.to_s == by_id[id].category_id.to_s
    end

    rule_ids = latest.values.filter_map { |_, metadata, _| metadata&.dig("rule_id") }.uniq
    rule_names = rule_ids.any? ? Rule.where(id: rule_ids).pluck(:id, :name).to_h : {}

    latest.transform_values do |source, metadata, at|
      new(source:, rule_name: rule_names[metadata&.dig("rule_id")].presence, recorded_at: at)
    end
  end

  def self.for(transaction)
    for_transactions([ transaction ])[transaction.id]
  end

  def initialize(source:, rule_name: nil, recorded_at: nil)
    @source = source
    @rule_name = rule_name
    @recorded_at = recorded_at
  end

  def icon
    { "rule" => "git-branch", "ai" => "sparkles", "bayes" => "chart-no-axes-column", "similar" => "copy", "agent" => "bot" }.fetch(source)
  end

  # For the cached row's key.
  def cache_key
    [ source, rule_name ]
  end
end
