require "test_helper"

class Ai::Generations::LearnCategoriesTest < ActiveSupport::TestCase
  GOLDEN = Rails.root.join("test/fixtures/files/ai_prompts")

  LOCALS = {
    corrections: [
      { name: "PADARIA PAO QUENTE 12/3", amount: "R$ 23,50", chosen: "Alimentação", suggested: "Restaurante", suggested_by: "rule \"Restaurantes\"" },
      { name: "PIX MARIA SILVA", amount: "R$ 180,00", chosen: "Diarista", suggested: nil, suggested_by: nil }
    ],
    categories: [ "Alimentação", "Diarista", "Restaurante" ],
    rules: [ { name: "Restaurantes", matches: "transaction_name like \"PADARIA\"", category: "Restaurante" } ],
    instructions: "- A Enfoque é a empresa do Diogo.",
    language: "pt-BR"
  }.freeze

  test "renders today's text" do
    route = Ai::Route.new(feature: :learn_categories, model: AiTestHelper.test_config.models.first, prompt: "learn_categories")
    rendered = Ai::Prompt.for(:learn_categories, default: "learn_categories", route:, family: nil, locale: nil, locals: LOCALS)

    assert_equal GOLDEN.join("learn_categories.instructions.txt").read, rendered.instructions
    assert_equal GOLDEN.join("learn_categories.input.txt").read, rendered.input
  end
end
