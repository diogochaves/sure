require_relative "ai_plumbing_bridge"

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
