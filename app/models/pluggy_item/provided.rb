# frozen_string_literal: true

module PluggyItem::Provided
  extend ActiveSupport::Concern

  # @param retries [Boolean] see Provider::Pluggy: only a sync waits and tries
  #   again
  def pluggy_provider(retries: false)
    return unless credentials_configured?

    Provider::Pluggy.new(client_id: client_id, client_secret: client_secret, item_id: pluggy_item_id, retries: retries)
  end
end
