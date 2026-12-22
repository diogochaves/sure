# frozen_string_literal: true

Rails.application.configure do
  # Where the Pluggy API is. PLUGGY_API_BASE_URL points it at another server,
  # such as a local mock.
  config.x.pluggy.base_url = ENV["PLUGGY_API_BASE_URL"].presence || "https://api.pluggy.ai"
end
