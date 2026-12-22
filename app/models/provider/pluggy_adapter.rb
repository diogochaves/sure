# frozen_string_literal: true

# Registers Pluggy in Sure: its panel in Bank sync, its card on the accounts
# page and its entries where an account is added or linked.
class Provider::PluggyAdapter < Provider::Base
  include Provider::Syncable
  include Provider::InstitutionMetadata

  Provider::Factory.register("PluggyAccount", self)

  declares_connection key: "pluggy", name: "Pluggy", panel: { auto_open: "pluggy" },
                      metadata: { region: "BR", kinds: %w[Bank], maturity: :alpha, logo_text: "Py", logo_color: "#16a34a", domain: "pluggy.ai" },
                      lists: {
                        settings_page: %i[active ordered],
                        settings_panel: ->(items) { items.active.ordered.includes(:syncs, :pluggy_accounts) },
                        accounts_index: ->(items) { items.ordered.includes(:syncs, :pluggy_accounts) }
                      }

  def self.supported_account_types
    %w[Depository CreditCard Loan Investment]
  end

  # Each bank is a connection, added and set up in Bank sync, so a new account
  # gets one entry, which leads there. Linking an existing account has to know
  # the bank, so that gets one entry per connection.
  def self.connection_configs(family:)
    return [] unless family.can_connect_pluggy?

    items = family.pluggy_items.active.with_credentials.ordered
    return [ new_account_config.merge(existing_account_path: existing_account_path_for(nil)) ] if items.empty?

    [ new_account_config ] + items.map do |item|
      {
        key: "pluggy_#{item.id}",
        name: I18n.t("pluggy_items.provider_connection.name", name: item.name),
        description: I18n.t("pluggy_items.provider_connection.description", name: item.name),
        can_connect: true,
        existing_account_path: existing_account_path_for(item)
      }
    end
  end

  def self.new_account_config
    {
      key: "pluggy",
      name: I18n.t("pluggy_items.provider_connection.default_name"),
      description: I18n.t("pluggy_items.provider_connection.default_description"),
      can_connect: true,
      new_account_path: ->(accountable_type, return_to) {
        Rails.application.routes.url_helpers.select_accounts_pluggy_items_path(accountable_type: accountable_type, return_to: return_to)
      }
    }
  end

  def self.existing_account_path_for(item)
    ->(account_id) {
      Rails.application.routes.url_helpers.select_existing_account_pluggy_items_path({ account_id: account_id, pluggy_item_id: item&.id }.compact)
    }
  end

  def provider_name
    "pluggy"
  end

  def sync_path
    Rails.application.routes.url_helpers.sync_pluggy_item_path(item)
  end

  def item
    provider_account.pluggy_item
  end

  # The bank, when Pluggy names it, else what the user called the connection.
  def institution_name
    item.institution_name.presence || item.name
  end

  delegate :institution_domain, :institution_url, :institution_color, to: :item
end
