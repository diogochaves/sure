# frozen_string_literal: true

class PluggyItemsController < ProviderItemsController
  # A block, since naming :require_admin! again would replace the parent's
  # check and leave every other action open.
  before_action(only: :connect_token) { require_admin! }

  # What a connection reads its bank with. Pluggy is asked about all three
  # together before one of them is saved.
  READ_WITH = %w[pluggy_item_id client_id client_secret].freeze

  # Each bank is a connection, added and set up in Settings → Bank sync, so
  # adding an account leads there instead of to one connection's accounts.
  def select_accounts
    return redirect_to settings_providers_path(pluggy: 1) unless turbo_frame_request?

    render partial: "pluggy_items/connect_in_settings", layout: false
  end

  def create
    self.item = family_items.build(item_params)
    @item.name = t("pluggy_items.default_connection_name") if @item.name.blank?
    copy_credentials(@item, from: params[:pluggy_item][:credentials_from])

    if usable_item_id?(@item) && save_unless_connected_meanwhile { @item.save }
      @item.sync_later
      redirect_to accounts_path(anchor: helpers.dom_id(@item)), notice: t(".success"), status: :see_other
    else
      # The form comes back with what was typed, except the secret.
      render_provider_panel(provider_key, alert: @item.errors.full_messages.join(", "), new_item: @item)
    end
  end

  def update
    attributes = item_params
    before = @item.slice(*READ_WITH)
    @item.assign_attributes(attributes)
    replaced_secret = @item.client_secret_was if @item.client_secret_changed? && !@item.client_id_changed?
    reads_differently = @item.slice(*READ_WITH) != before
    usable = !reads_differently || usable_item_id?(@item)
    @item.restore_attributes

    if usable && save_unless_connected_meanwhile(checked: (before if reads_differently)) { update_connection(attributes, replaced_secret) }
      if reads_differently
        [ @item, *@siblings_to_sync ].each { |item| item.sync_later unless item.syncing? }
      end
      render_provider_panel(provider_key, notice: t(".success"), fallback_path: accounts_path,
                            pluggy_items: declaration[:lists][:settings_panel].call(family_items))
    else
      render_provider_panel(provider_key, alert: @item.errors.full_messages.join(", "))
    end
  end

  # The item is deleted at Pluggy before anything is removed here, so when
  # Pluggy cannot be reached the user can simply try again.
  def destroy
    upstream_item_id = @item.pluggy_item_id
    result = @item.delete_upstream_item
    return redirect_to accounts_path, alert: t(".pluggy_unreachable"), status: :see_other if result == :unreachable
    # Another Item ID saved meanwhile is another bank, and was not deleted.
    return redirect_to accounts_path, alert: t(".connection_changed"), status: :see_other if @item.reload.pluggy_item_id != upstream_item_id

    super
    # Gone from Sure, but the user still has something to do.
    flash.alert = t(".login_kept") if result == :refused && @item.scheduled_for_deletion?
  end

  # The token Pluggy Connect opens with, made with the credentials in the
  # form or, to reconnect, with those of the connection.
  def connect_token
    reconnecting = params.dig(:pluggy_item, :reconnect).present?
    if reconnecting
      item = family_items.active.find(params[:pluggy_item][:reconnect])
    else
      item = family_items.build(params.fetch(:pluggy_item, {}).permit(:client_id, :client_secret))
      copy_credentials(item, from: params.dig(:pluggy_item, :credentials_from))
    end
    return render json: { error: t("pluggy_items.errors.credentials_required") }, status: :unprocessable_entity unless item.credentials_configured?

    response.headers["Cache-Control"] = "no-store"
    render json: { access_token: item.pluggy_provider.connect_token(client_user_id: item.client_user_id, reconnect: reconnecting) }
  rescue Provider::Pluggy::Error => e
    DebugLogEntry.capture(
      category: "provider_sync_error", level: "warn", message: "Pluggy Connect token failed", source: self.class.name,
      provider_key: "pluggy", family: Current.family, metadata: { error_class: e.class.name, error_type: e.error_type }
    )
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

    def item_params
      permitted = params.require(:pluggy_item).permit(:name, :client_id, :client_secret, :pluggy_item_id)
      # The edit form leaves a stored credential blank, which keeps it.
      @item ? permitted.reject { |param, value| param.in?(%w[client_id client_secret]) && value.blank? } : permitted
    end

    # Credentials typed in the form win over the connection chosen there.
    def copy_credentials(item, from:)
      return if item.client_secret.present?

      source = family_items.credential_sources_for(Current.user).find_by(id: from) if from.present?
      return unless source

      # The id is kept so a form sent back with an error still shows the choice.
      item.assign_attributes(credentials_from: source.id, client_id: source.client_id, client_secret: source.client_secret)
    end

    # A new secret replaces the old one in Pluggy's application, so it also
    # goes to the owner's other connections that used the old one. Another
    # client id is another application, which cannot read their items.
    def update_connection(attributes, replaced_secret)
      saved = account_flow_class.update_item_with_cache_expiration(@item, family: Current.family, attributes: attributes)
      if saved && replaced_secret
        siblings = family_items.active.where(owner_id: @item.owner_id, client_id: @item.client_id, client_secret: replaced_secret)
        @siblings_to_sync = siblings.to_a
        siblings.update_all(client_secret: @item.client_secret, updated_at: Time.current)
      end
      saved
    end

    # Asks Pluggy whether these credentials read this Item ID, and adds an
    # error saying why when they do not.
    def usable_item_id?(item)
      # A sync under way is reading the bank the connection has now.
      problem = :item_syncing if item.persisted? && item.pluggy_item_id_changed? && item.syncing?
      problem ||= item.upstream_item_problem
      item.errors.add(:base, t("pluggy_items.errors.#{problem}")) if problem
      problem.nil?
    end

    # Pluggy is asked outside any lock, so two requests for one Item ID can
    # both pass that check, and a sync can start meanwhile. The second waits
    # here, and is then undone.
    #
    # @param checked [Hash, nil] what the connection had when Pluggy was asked:
    #   an edit saved since then was checked with other values.
    def save_unless_connected_meanwhile(checked: nil)
      Current.family.with_lock do
        if checked && @item.reload.slice(*READ_WITH) != checked
          @item.errors.add(:base, t("pluggy_items.errors.connection_changed"))
          next false
        end

        saved = yield
        if saved && @item.saved_change_to_pluggy_item_id?
          problem = :item_already_connected if @item.connected_elsewhere?
          problem ||= :item_syncing if @item.syncing?
        end
        if problem
          @item.errors.add(:base, t("pluggy_items.errors.#{problem}"))
          raise ActiveRecord::Rollback
        end
        saved
      end
    end
end
