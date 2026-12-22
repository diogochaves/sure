# frozen_string_literal: true

require "test_helper"

class PluggyItemsProviderKitTest < ActionDispatch::IntegrationTest
  include ProviderItemsControllerTests

  setup { PluggyItem.any_instance.stubs(:delete_upstream_item).returns(true) }

  private
    def provider_item
      @provider_item ||= pluggy_items(:one)
    end
end
