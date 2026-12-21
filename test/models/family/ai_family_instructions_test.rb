require "test_helper"

class Family::AiFamilyInstructionsTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
  end

  test "no instructions add nothing" do
    assert_equal "", @family.ai_family_instructions_section
    assert_not_includes instructions(:categorize, "categorize_transactions"), "About this household"
  end

  test "categorization gets the notes after its stock prompt" do
    @family.update!(ai_family_instructions: "Pix de 250 do avô é a natação.")

    text = instructions(:categorize, "categorize_transactions")

    assert text.start_with?(@family.ai_prompt_default(:categorize_transactions).strip.first(40))
    assert text.end_with?("Pix de 250 do avô é a natação.\n")
  end

  test "the notes follow an override too, which still sets the format" do
    @family.update!(ai_prompt_categorize_transactions: "CATEGORIZE", ai_family_instructions: "Nota")

    assert_match(/\ACATEGORIZE\n\n## About this household.*Nota\n\z/m, instructions(:categorize, "categorize_transactions"))
  end

  test "merchant detection does not get them" do
    @family.update!(ai_family_instructions: "Nota")

    assert_not_includes instructions(:detect_merchants, "detect_merchants"), "Nota"
  end

  test "chat gets them after the static block, before the session context" do
    chat = chats(:one)
    chat.user.family.update!(ai_family_instructions: "A Enfoque é a empresa do Diogo.")

    text = Assistant.config_for(chat)[:instructions]

    assert text.start_with?(Assistant::Configurable::STATIC_INSTRUCTIONS)
    assert_operator text.index("A Enfoque é a empresa do Diogo."), :<, text.index("## Session context")
  end

  test "too long is invalid" do
    @family.ai_family_instructions = "a" * (Family::AiPromptable::FAMILY_INSTRUCTIONS_MAX_LENGTH + 1)

    assert_not @family.valid?
  end

  private
    def instructions(feature, prompt)
      endpoint = Ai::Config::Endpoint.new(name: :compatible, protocol: :compatible, api_key: "test-key")
      route = Ai::Route.new(feature:, model: Ai::Config::Model.new(endpoint:, name: "m"), prompt:)
      Ai::Prompt.for(feature, default: prompt, route:, family: @family, locale: nil,
                     locals: { transactions: [], categories: [], merchants: [] }).instructions
    end
end
