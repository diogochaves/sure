# frozen_string_literal: true

class PluggyItem::AccountFlow < ProviderItem::AccountFlow
  def self.cache_sensitive_params
    %i[client_id client_secret pluggy_item_id]
  end

  private

    def provider_error_class
      Provider::Pluggy::Error
    end

    def resolve_item(id)
      PluggyItem.resolve_for(family: family, pluggy_item_id: id)
    end

    def fetch_accounts
      raise NoApiTokenError unless item&.credentials_configured? && item.pluggy_item_id.present?

      @fetched_accounts = item.pluggy_provider.get_accounts.map(&:with_indifferent_access)
    end

    # Pluggy has two types of account, BANK and CREDIT, and CREDIT is a card.
    def account_offered_as?(account, accountable_type)
      (account.with_indifferent_access[:type] == "CREDIT") == (accountable_type == "CreditCard")
    end

    def provider_account_offered_as?(pluggy_account, accountable_type)
      (pluggy_account.account_type == "CREDIT") == (accountable_type == "CreditCard")
    end

    def provider_account_snapshot_changed?(pluggy_account, account_data)
      pluggy_account.raw_payload.to_h.deep_stringify_keys != account_data.to_h.deep_stringify_keys
    end

    def upsert_provider_account!(_account_id, account_data)
      name = PluggyItem::Importer.new(item).account_name(account_data, @fetched_accounts || accounts)
      PluggyAccount.upsert_from_pluggy!(account_data, pluggy_item: item, name: name)
    end
end
