# Turns the categories a user chose by hand (Transaction::CategoryCorrections)
# into proposals the user approves one by one: a new rule, a line for the
# household instructions, or a warning about a rule that keeps misfiring.
# One request per analysis; nothing is applied from the answer itself.
class Ai::Generations::LearnCategories < Ai::Generation
  feature :learn_categories
  prompt "learn_categories"
  schema_name "category_learning"

  KINDS = %w[new_rule instruction rule_warning].freeze

  SCHEMA = {
    type: "object",
    properties: {
      proposals: {
        type: "array",
        items: {
          type: "object",
          properties: {
            kind:          { type: "string", enum: KINDS },
            match_text:    { type: %w[string null] },
            category_name: { type: %w[string null] },
            rule_name:     { type: %w[string null] },
            instruction:   { type: %w[string null] },
            reason:        { type: "string" }
          },
          required: %w[kind match_text category_name rule_name instruction reason],
          additionalProperties: false
        }
      }
    },
    required: %w[proposals],
    additionalProperties: false
  }.freeze
  schema SCHEMA

  # corrections: [{ name:, amount:, chosen:, suggested:, suggested_by: }]; categories: names;
  # rules: [{ name:, matches:, category: }]; instructions: the household notes; language: the
  # language the proposals are written in.
  def initialize(corrections:, categories:, rules:, instructions:, language:, family:, user: nil)
    super(family:, user:)
    @corrections, @categories, @rules, @instructions, @language = corrections, categories, rules, instructions, language
  end

  def prompt_locals
    { corrections: @corrections, categories: @categories, rules: @rules, instructions: @instructions, language: @language }
  end
end
