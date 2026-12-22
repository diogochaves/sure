# frozen_string_literal: true

require "test_helper"

# The shared flow is covered by PluggyItem::LifecycleTest; this is what Pluggy
# adds when it refuses the credentials.
class PluggyItem::AccountFlowTest < ActiveSupport::TestCase
  setup do
    @item = pluggy_items(:one)
    @flow = PluggyItem::AccountFlow.new(family: @item.family, item: @item)
  end

  test "refused credentials say what to do and mark the connection" do
    {
      unauthorized: I18n.t("provider_items.provider_errors.unauthorized"),
      access_forbidden: I18n.t("provider_items.provider_errors.access_forbidden"),
      client_secret_expired: I18n.t("pluggy_items.api_errors.client_secret_expired")
    }.each do |error_type, message|
      @item.update!(status: :good)
      Provider::Pluggy.any_instance.stubs(:get_accounts).raises(Provider::Pluggy::AuthenticationError.new("x", error_type))

      assert_includes @flow.import_accounts_with_user_facing_error, message
      assert_predicate @item.reload, :requires_update?, error_type
    end
  end

  test "Pluggy out of reach leaves the connection's status alone" do
    Provider::Pluggy.any_instance.stubs(:get_accounts).raises(Provider::Pluggy::Error.new("x", :network_error))

    assert_includes @flow.import_accounts_with_user_facing_error, I18n.t("provider_items.provider_errors.unavailable")
    assert_predicate @item.reload, :good?
  end
end
