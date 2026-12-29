# frozen_string_literal: true

class PluggyItem::Syncer < ProviderItem::Syncer
  # The connection's warning also goes in the sync's summary. The kit's hook
  # for warnings runs only with linked accounts, and this one is about the
  # whole connection.
  def perform_sync(sync)
    super

    warning = provider_item.connection_warning
    return unless warning

    message = I18n.t("pluggy_items.pluggy_item.warnings.#{warning[:code]}.title", **warning.except(:code))
    collect_data_quality_stats(sync, warnings: 1, details: [ { message: message, severity: "warning", code: warning[:code].to_s } ])
  end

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
