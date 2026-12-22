# frozen_string_literal: true

require "test_helper"

class PluggyItem::LifecycleTest < ActiveSupport::TestCase
  include ProviderItemLifecycleTests

  private
    def provider_item
      @provider_item ||= pluggy_items(:one)
    end

    def other_provider_account
      @other_provider_account ||= lunchflow_accounts(:investment_account)
    end

    def selectable_accountable_type
      "Depository"
    end

    def provider_api_error
      @provider_api_error ||= Provider::Pluggy::Error.new("Pluggy is unavailable", :fetch_failed)
    end

    # The kit's subtype test sets up "subtype-1" as a card, which only a
    # CREDIT account is offered as.
    def api_accounts_for(account_ids)
      account_ids.map { |id| { id: id, name: "Conta #{id}", type: id == "subtype-1" ? "CREDIT" : "BANK", currencyCode: "BRL" } }
    end
end
