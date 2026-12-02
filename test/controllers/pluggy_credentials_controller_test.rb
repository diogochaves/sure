# frozen_string_literal: true

require "test_helper"

class PluggyCredentialsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    ensure_tailwind_build
    sign_in users(:family_admin)
    @family = users(:family_admin).family
  end

  test "create adds a Pluggy account after Pluggy accepts its credentials" do
    Provider::Pluggy.expects(:api_key).with(client_id: "wife-client", client_secret: "wife-secret", force: true).returns("key")

    assert_difference -> { @family.pluggy_credentials.count }, 1 do
      post pluggy_credentials_url,
           params: { pluggy_credential: { name: "Esposa", client_id: "wife-client", client_secret: "wife-secret" } },
           headers: { "Turbo-Frame" => "drawer" }
    end

    assert_response :success
    assert_includes response.body, I18n.t("pluggy_credentials.create.success")
    credential = @family.pluggy_credentials.find_by!(name: "Esposa")
    assert_equal "wife-secret", credential.client_secret
    assert_includes response.body, %(id="#{ActionView::RecordIdentifier.dom_id(credential)}")
  end

  test "create refuses credentials Pluggy rejects" do
    Provider::Pluggy.stubs(:api_key).raises(Provider::Pluggy::AuthenticationError.new("bad", :unauthorized))

    assert_no_difference -> { PluggyCredential.count } do
      post pluggy_credentials_url, params: { pluggy_credential: { name: "X", client_id: "c", client_secret: "wrong" } }
    end

    assert_redirected_to settings_providers_path
    assert_includes flash[:alert], I18n.t("pluggy_credentials.errors.invalid_credentials")
  end

  test "update with blank credential fields only renames the account" do
    credential = pluggy_credentials(:one)
    Provider::Pluggy.expects(:api_key).never

    patch pluggy_credential_url(credential), params: { pluggy_credential: { name: "Diogo", client_id: "", client_secret: "" } }

    assert_redirected_to settings_providers_path
    credential.reload
    assert_equal "Diogo", credential.name
    assert_equal "test_secret", credential.client_secret
  end

  test "update with a new secret rewrites every connection of the account" do
    credential = pluggy_credentials(:one)
    Provider::Pluggy.expects(:api_key).with(client_id: "test_client", client_secret: "rotated", force: true).returns("key")

    patch pluggy_credential_url(credential), params: { pluggy_credential: { client_secret: "rotated" } }

    assert_redirected_to settings_providers_path
    assert_equal "rotated", pluggy_items(:one).reload.client_secret
  end

  test "destroy removes the account and schedules its connections for deletion" do
    credential = pluggy_credentials(:one)

    delete pluggy_credential_url(credential)

    assert_redirected_to settings_providers_path
    assert_not PluggyCredential.exists?(credential.id)
    assert pluggy_items(:one).reload.scheduled_for_deletion?
  end

  test "another family's Pluggy account is not found" do
    other = families(:empty).pluggy_credentials.create!(name: "Other", client_id: "c", client_secret: "s")

    delete pluggy_credential_url(other)

    assert_response :not_found
    assert PluggyCredential.exists?(other.id)
  end
end
