# frozen_string_literal: true

Rails.application.configure do
  # Where the Pluggy API is. PLUGGY_API_BASE_URL points it at another server,
  # such as a local mock.
  config.x.pluggy.base_url = ENV["PLUGGY_API_BASE_URL"].presence || "https://api.pluggy.ai"

  # Whether pending transactions are imported: PLUGGY_INCLUDE_PENDING when it
  # is set, else nil, and the instance's own setting decides.
  pending = ENV["PLUGGY_INCLUDE_PENDING"].to_s.strip.downcase
  config.x.pluggy.include_pending = pending.blank? ? nil : !pending.in?(%w[0 false no])
end
