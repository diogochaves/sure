# frozen_string_literal: true

require "test_helper"

class PluggyItemsProviderKitTest < ActionDispatch::IntegrationTest
  include ProviderItemsControllerTests

  private
    def provider_item
      @provider_item ||= pluggy_items(:one)
    end
end
