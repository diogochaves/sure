# frozen_string_literal: true

# Pluggy accounts: the client id and secret that the family's Pluggy
# connections are grouped under.
class PluggyCredentialsController < ApplicationController
  include PluggyItems::PanelResponses

  before_action :require_admin!
  before_action :set_pluggy_credential, only: [ :update, :destroy ]

  def create
    @pluggy_credential = Current.family.pluggy_credentials.build(pluggy_credential_params)

    if save_with_verified_credentials(@pluggy_credential)
      render_pluggy_panel(notice: t(".success"), selected_credential: @pluggy_credential)
    else
      render_pluggy_panel(error: @pluggy_credential.errors.full_messages.to_sentence, status: :unprocessable_entity)
    end
  end

  def update
    # Credential fields render blank (they never echo the stored secret), so a
    # blank one means "keep the current value".
    @pluggy_credential.assign_attributes(pluggy_credential_params.compact_blank)

    if save_with_verified_credentials(@pluggy_credential)
      render_pluggy_panel(notice: t(".success"), selected_credential: @pluggy_credential)
    else
      render_pluggy_panel(error: @pluggy_credential.errors.full_messages.to_sentence, selected_credential: @pluggy_credential, status: :unprocessable_entity)
    end
  end

  def destroy
    @pluggy_credential.destroy_with_connections!
    render_pluggy_panel(notice: t(".success"))
  end

  private

    def set_pluggy_credential
      @pluggy_credential = Current.family.pluggy_credentials.find(params[:id])
    end

    def pluggy_credential_params
      params.require(:pluggy_credential).permit(:name, :client_id, :client_secret)
    end

    def save_with_verified_credentials(credential)
      return false unless credential.valid?

      credentials_changed = credential.new_record? || credential.client_id_changed? || credential.client_secret_changed?
      if credentials_changed && !credential.credentials_valid?
        credential.errors.add(:base, t("pluggy_credentials.errors.invalid_credentials"))
        return false
      end

      credential.save
    end
end
