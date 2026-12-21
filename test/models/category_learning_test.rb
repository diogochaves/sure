require "test_helper"

class CategoryLearningTest < ActiveSupport::TestCase
  ai_capsule!
  include ActiveJob::TestHelper
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @food = categories(:food_and_drink)
    @entry = create_transaction(name: "PADARIA PAO QUENTE", amount: 23)
    choose(@entry.transaction, @food)
    use_ai_routes
  end

  test "asks once with the hand-picked categories and stores open proposals" do
    requests = stub_ai(:learn_categories, returns: { proposals: [
      proposal(kind: "new_rule", match_text: "PADARIA", category_name: @food.name, rule_name: "Padarias"),
      proposal(kind: "new_rule", match_text: "X", category_name: "Categoria que não existe"),
      proposal(kind: "instruction", instruction: "Padaria é alimentação.")
    ] })

    learning = run_learning(CategoryLearning.start!(family: @family, user: @user))

    assert learning.complete?
    assert_equal 1, requests.size
    assert_includes requests.first.input, "PADARIA PAO QUENTE"
    assert_equal %w[new_rule instruction], learning.proposals.map { _1["kind"] }, "a rule for a category that doesn't exist is dropped"
    assert learning.proposals.all? { _1["state"] == "open" }
    assert_nil @family.reload.ai_corrections_analyzed_at, "nothing counts as learned until every proposal is decided"
  end

  test "applying a rule creates it; deciding the last one marks the corrections learned" do
    stub_ai(:learn_categories, returns: { proposals: [
      proposal(kind: "new_rule", match_text: "PADARIA", category_name: @food.name, rule_name: "Padarias"),
      proposal(kind: "instruction", instruction: "Padaria é alimentação.")
    ] })
    learning = run_learning(CategoryLearning.start!(family: @family, user: @user))

    assert_difference -> { @family.rules.count } do
      learning.apply_proposal!(0)
    end
    rule = @family.rules.order(:created_at).last
    assert_equal "Padarias", rule.name
    assert_equal [ "PADARIA" ], rule.conditions.map(&:value)

    learning.dismiss_proposal!(1)

    assert_equal %w[applied dismissed], learning.reload.proposals.map { _1["state"] }
    assert_in_delta learning.corrections_until, @family.reload.ai_corrections_analyzed_at, 1
    assert_not_includes @family.ai_family_instructions.to_s, "Padaria"
    assert_raises(CategoryLearning::Error) { learning.apply_proposal!(0) }
  end

  test "an instruction is appended to the household notes" do
    @family.update!(ai_family_instructions: "- Linha antiga")
    stub_ai(:learn_categories, returns: { proposals: [ proposal(kind: "instruction", instruction: "Pix para Maria é a diarista.") ] })
    learning = run_learning(CategoryLearning.start!(family: @family, user: @user))

    learning.apply_proposal!(0)

    assert_equal "- Linha antiga\n- Pix para Maria é a diarista.", @family.reload.ai_family_instructions
  end

  test "no proposals still counts the corrections as seen" do
    stub_ai(:learn_categories, returns: { proposals: [] })

    learning = run_learning(CategoryLearning.start!(family: @family, user: @user))

    assert learning.complete?
    assert_not_nil @family.reload.ai_corrections_analyzed_at
  end

  test "a failure keeps a safe code" do
    stub_ai(:learn_categories, raises: Ai::Error::InvalidOutput.new("secret detail"))

    learning = run_learning(CategoryLearning.start!(family: @family, user: @user))

    assert learning.failed?
    assert_equal "generation_failed", learning.error
  end

  private
    def choose(transaction, category)
      transaction.update!(category: category)
      transaction.lock_attr!(:category_id)
    end

    def proposal(**fields)
      { kind: nil, match_text: nil, category_name: nil, rule_name: nil, instruction: nil, reason: "porque sim" }.merge(fields)
    end

    def run_learning(learning)
      perform_enqueued_jobs(only: [ Ai::GenerationJob ])
      learning.reload
    end
end
