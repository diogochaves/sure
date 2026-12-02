# frozen_string_literal: true

# Re-renders the Pluggy providers panel after a change, keeping the edited
# Pluggy account's section open. The panel lives both on the providers page and
# in the Connect drawer, so a Turbo request refreshes both copies.
module PluggyItems::PanelResponses
  extend ActiveSupport::Concern

  private

    def render_pluggy_panel(notice: nil, error: nil, selected_credential: nil, status: :ok)
      unless turbo_frame_request?
        return redirect_to settings_providers_path, alert: error, status: :see_other if error
        return redirect_to settings_providers_path, notice: notice, status: :see_other
      end

      locals = { notice_message: notice, error_message: error, selected_credential_id: selected_credential&.id }
      render turbo_stream: [
        turbo_stream.update("pluggy-connect-form", partial: "settings/providers/pluggy_panel", locals: locals),
        turbo_stream.replace("pluggy-providers-panel", partial: "settings/providers/pluggy_panel", locals: locals)
      ], status: status
    end
end
