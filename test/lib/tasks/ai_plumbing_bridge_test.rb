require "test_helper"
require Rails.root.join("lib/tasks/ai_plumbing_bridge")

class AiPlumbingBridgeTest < ActiveSupport::TestCase
  setup do
    @connection = ActiveRecord::Base.connection
    @connection.execute("DELETE FROM schema_migrations WHERE version = '#{AiPlumbingBridge::CONSOLIDATED_VERSION}'")
  end

  test "records the consolidated migration where all 19 originals ran" do
    record(AiPlumbingBridge::FOLDED_VERSIONS)

    assert AiPlumbingBridge.adopt!(@connection)
    assert recorded?(AiPlumbingBridge::CONSOLIDATED_VERSION)
    assert_not AiPlumbingBridge.adopt!(@connection), "a second run changes nothing"
  end

  test "leaves a database that ran only some of the originals alone" do
    record(AiPlumbingBridge::FOLDED_VERSIONS.first(18))

    assert_not AiPlumbingBridge.adopt!(@connection)
    assert_not recorded?(AiPlumbingBridge::CONSOLIDATED_VERSION)
  end

  # In a Rake application of its own, so the suite's tasks are left as they are.
  test "runs before db:prepare and db:migrate" do
    Rake.with_application(Rake::Application.new) do
      %w[db:load_config db:prepare db:migrate].each { Rake::Task.define_task(_1) }
      load Rails.root.join("lib/tasks/ai_plumbing_bridge.rake")

      %w[db:prepare db:migrate].each do |name|
        assert_includes Rake::Task[name].prerequisites, "db:adopt_consolidated_ai_plumbing"
      end
    end
  end

  private
    def record(versions)
      @connection.execute("DELETE FROM schema_migrations WHERE version IN (#{versions.map { @connection.quote(_1) }.join(',')})")
      versions.each { @connection.execute("INSERT INTO schema_migrations (version) VALUES (#{@connection.quote(_1)})") }
    end

    def recorded?(version)
      @connection.select_value("SELECT 1 FROM schema_migrations WHERE version = #{@connection.quote(version)}").present?
    end
end
