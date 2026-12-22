# frozen_string_literal: true

class PluggyItem::Syncer < ProviderItem::Syncer
  private

    # An expired client secret has its own message: the user has to generate a
    # new one, not check the one typed.
    def user_safe_error_message(error)
      return super unless error.is_a?(Provider::Pluggy::AuthenticationError) && error.error_type == :client_secret_expired

      I18n.t("pluggy_items.syncer.client_secret_expired")
    end

    def credentials_error?(error)
      error.is_a?(Provider::Pluggy::AuthenticationError)
    end
end
