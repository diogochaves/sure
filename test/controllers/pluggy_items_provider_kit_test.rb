# frozen_string_literal: true

require "test_helper"

class PluggyItemsProviderKitTest < ActionDispatch::IntegrationTest
  include ProviderItemsControllerTests

  setup { PluggyItem.any_instance.stubs(:delete_upstream_item).returns(:done) }

  private
    def provider_item
      @provider_item ||= pluggy_items(:one)
    end

    # It leads to Settings, where each bank is added as a connection
    # (PluggyItemsControllerTest).
    def new_account_picker?
      false
    end
end
