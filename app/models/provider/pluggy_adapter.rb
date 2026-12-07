class Provider::PluggyAdapter < Provider::Base
  include Provider::Syncable
  include Provider::InstitutionMetadata

  # Register this adapter with the factory
  Provider::Factory.register("PluggyAccount", self)

  declares_connection key: "pluggy", name: "Pluggy", panel: true,
                      metadata: { region: "BR", kinds: %w[Bank Investment], maturity: :alpha, logo_text: "Py", logo_color: "#16a34a", domain: "pluggy.ai" },
                      lists: {
                        settings_page: %i[active ordered],
                        # Grouped by the person who connected them, newest first.
                        settings_panel: ->(items) { items.active.includes(:owner, :syncs, :pluggy_accounts).order(:owner_id, created_at: :desc) },
                        accounts_index: ->(items) { items.ordered.with_attached_logo.includes(:syncs, :pluggy_accounts) }
                      }

  # Define which account types this provider supports
  # A connection's investment account and its other accounts both report a
  # purchase or redemption: the bank account its own side, the investment's
  # cash entries the other. Pairing them would turn every application into an
  # investment contribution, so automatic matching leaves such pairs alone,
  # as they were before investment movements were imported.
  def self.auto_match_exclusion_sql(inflow_accounts_alias, outflow_accounts_alias)
    <<~SQL.squish
      EXISTS (
        SELECT 1
        FROM account_providers inflow_pluggy_links
        JOIN pluggy_accounts inflow_pluggy_accounts ON inflow_pluggy_accounts.id = inflow_pluggy_links.provider_id
        JOIN account_providers outflow_pluggy_links ON (
          outflow_pluggy_links.account_id = #{outflow_accounts_alias}.id AND
          outflow_pluggy_links.provider_type = 'PluggyAccount'
        )
        JOIN pluggy_accounts outflow_pluggy_accounts ON outflow_pluggy_accounts.id = outflow_pluggy_links.provider_id
        WHERE
          inflow_pluggy_links.account_id = #{inflow_accounts_alias}.id AND
          inflow_pluggy_links.provider_type = 'PluggyAccount' AND
          outflow_pluggy_accounts.pluggy_item_id = inflow_pluggy_accounts.pluggy_item_id AND
          'investment' IN (LOWER(inflow_pluggy_accounts.account_type), LOWER(outflow_pluggy_accounts.account_type))
      )
    SQL
  end

  def self.supported_account_types
    # Banking providers typically support these account types
    %w[Depository CreditCard Loan Investment]
  end

  # Returns connection configurations for this provider
  def self.connection_configs(family:)
    return [] unless family.can_connect_pluggy?

    [ {
      key: "pluggy",
      name: "Pluggy",
      description: "Connect to your bank via Pluggy",
      can_connect: true,
      new_account_path: ->(accountable_type, return_to) {
        Rails.application.routes.url_helpers.select_accounts_pluggy_items_path(
          accountable_type: accountable_type,
          return_to: return_to
        )
      },
      existing_account_path: ->(account_id) {
        Rails.application.routes.url_helpers.select_existing_account_pluggy_items_path(
          account_id: account_id
        )
      }
    } ]
  end

  def provider_name
    "pluggy"
  end

  # Build a Pluggy provider instance with family-specific credentials
  # @param family [Family] The family to get credentials for (required)
  # @return [PluggyItem::Provider, nil] Returns nil if credentials are not configured
  def self.build_provider(family: nil)
    return nil unless family.present?

    # Get family-specific credentials
    pluggy_item = family.pluggy_items.active.with_credentials.ordered.first
    return nil unless pluggy_item

    PluggyItem::Provider.new(pluggy_item)
  end

  def sync_path
    Rails.application.routes.url_helpers.sync_pluggy_item_path(item)
  end

  def item
    provider_account.pluggy_item
  end


  def institution_domain
    metadata = provider_account.institution_metadata
    return nil unless metadata.present?

    domain = metadata["domain"]
    url = metadata["url"]

    # Derive domain from URL if missing
    if domain.blank? && url.present?
      begin
        domain = URI.parse(url).host&.gsub(/^www\./, "")
      rescue URI::InvalidURIError
        Rails.logger.warn("Invalid institution URL for Pluggy account #{provider_account.id}: #{url}")
      end
    end

    domain
  end

  def institution_name
    metadata = provider_account.institution_metadata
    return nil unless metadata.present?

    metadata["name"] || item&.institution_name
  end

  def institution_url
    metadata = provider_account.institution_metadata
    return nil unless metadata.present?

    metadata["url"] || item&.institution_url
  end

  def institution_color
    item&.institution_color
  end
end
