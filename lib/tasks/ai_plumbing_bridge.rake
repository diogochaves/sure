# This fork ran the 19 AI plumbing migrations one by one before upstream
# folded them into 20261205005000_consolidate_ai_plumbing (#6165), which
# assumes none of them ever ran and fails on a database that has them
# (family_documents.account_id already exists). When all 19 are recorded and
# the consolidated one is not, the schema already matches what it builds, so
# it is recorded as run. Any other database is left alone.
module AiPlumbingBridge
  CONSOLIDATED_VERSION = "20261205005000"
  FOLDED_VERSIONS = %w[
    20260905120000 20261106130000 20261106140000 20261106150000 20261107090000
    20261109120000 20261117000000 20261119000000 20261119000001 20261121000000
    20261121093556 20261122000000 20261122120000 20261122130000 20261124120200
    20261125100000 20261126000000 20261202000000 20261203000000
  ].freeze

  # Returns true when it recorded the consolidated version.
  def self.adopt!(connection = ActiveRecord::Base.connection)
    return false unless connection.table_exists?(:schema_migrations)

    recorded = connection.select_values("SELECT version FROM schema_migrations").to_set
    return false if recorded.include?(CONSOLIDATED_VERSION)
    return false unless FOLDED_VERSIONS.all? { |v| recorded.include?(v) }

    connection.execute("INSERT INTO schema_migrations (version) VALUES (#{connection.quote(CONSOLIDATED_VERSION)})")
    true
  end
end

namespace :db do
  desc "Record the consolidated AI plumbing migration as run where its 19 originals already ran"
  task adopt_consolidated_ai_plumbing: :load_config do
    ActiveRecord::Base.establish_connection unless ActiveRecord::Base.connected?
    if AiPlumbingBridge.adopt!
      puts "Recorded #{AiPlumbingBridge::CONSOLIDATED_VERSION} as run: its 19 original migrations already ran here."
    end
  rescue ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished
    # A database that does not exist yet has nothing to adopt; db:prepare creates it.
  end
end

%w[db:prepare db:migrate].each do |name|
  Rake::Task[name].enhance([ "db:adopt_consolidated_ai_plumbing" ]) if Rake::Task.task_defined?(name)
end
