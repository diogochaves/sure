# frozen_string_literal: true

require "test_helper"

class PluggyCredentialTest < ActiveSupport::TestCase
  test "build_connection copies the account's credentials into the connection" do
    credential = pluggy_credentials(:one)
    item = credential.build_connection(name: "Itaú", pluggy_item_id: "item-2")

    assert_equal credential.family, item.family
    assert_equal "test_client", item.client_id
    assert_equal "test_secret", item.client_secret
    assert_equal credential, item.pluggy_credential
  end

  test "changing the secret rewrites it on every connection" do
    credential = pluggy_credentials(:one)
    credential.update!(client_secret: "rotated")

    assert_equal "rotated", pluggy_items(:one).reload.client_secret
  end

  test "credentials are encrypted at rest" do
    credential = pluggy_credentials(:one)
    credential.update!(client_secret: "plain-secret")

    raw = PluggyCredential.connection.select_value("SELECT client_secret FROM pluggy_credentials WHERE id = #{PluggyCredential.connection.quote(credential.id)}")
    refute_includes raw, "plain-secret"
  end
end
