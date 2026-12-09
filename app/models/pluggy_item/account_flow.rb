# frozen_string_literal: true

class PluggyItem::AccountFlow < ProviderItem::AccountFlow
  def self.cache_sensitive_params
    %i[client_id client_secret pluggy_item_id]
  end

  # The base flow on this fork links whatever id is posted; upstream checks
  # account_offered_as? there too. Until the fork catches up, the Pluggy flow
  # applies it itself, so a card or a bank account cannot be linked as an
  # investment, nor a container as a bank account.
  def link_existing_account!(account:, provider_account_id:)
    account_data = indexed_accounts[provider_account_id.to_s]
    raise AccountNotFoundError unless account_data && account_offered_as?(account_data, account.accountable_type)

    super
  end

  def link_new_accounts!(account_ids:, accountable_type:)
    offered = indexed_accounts
    account_ids = account_ids.select { |id| (data = offered[id.to_s]) && account_offered_as?(data, accountable_type) }
    super(account_ids: account_ids, accountable_type: accountable_type)
  end

  private

    # One Pluggy request per link, however many times the flow indexes them.
    def indexed_accounts
      @indexed_accounts ||= super
    end

    def provider_error_class
      Provider::Pluggy::Error
    end

    def resolve_item(id)
      PluggyItem.resolve_for(family: family, pluggy_item_id: id)
    end

    def fetch_accounts
      raise NoApiTokenError unless item&.credentials_configured? && item.pluggy_item_id.present?

      accounts = item.pluggy_provider.get_accounts.map { |account| account.to_h.with_indifferent_access }
      accounts + local_accounts(accounts)
    end

    # The investment container the importer synthesizes when /accounts lists
    # no investment account, and the loans it reads from /loans, exist only
    # here, so they are offered from their stored payload.
    def local_accounts(accounts)
      listed_ids = accounts.map { |account| account[:id].to_s }
      item.pluggy_accounts
          .where("pluggy_accounts.account_id LIKE ? OR pluggy_accounts.account_id LIKE ?", "synthetic-investment-%", "#{PluggyAccount::LOAN_ID_PREFIX}%")
          .where.not(account_id: listed_ids)
          .filter_map { |container| container.raw_payload.presence&.to_h&.with_indifferent_access }
    end

    def account_offered_as?(account, accountable_type)
      offered_as?(account.with_indifferent_access[:type], accountable_type)
    end

    def provider_account_offered_as?(provider_account, accountable_type)
      offered_as?(provider_account.account_type, accountable_type)
    end

    # Pluggy types an account BANK or CREDIT, an investment container
    # INVESTMENT and a loan LOAN: a card is offered only as a credit card, a
    # container only as an investment, a loan only as a loan, and a bank
    # account as anything else.
    def offered_as?(pluggy_type, accountable_type)
      case pluggy_type.to_s.downcase
      when "credit" then accountable_type == "CreditCard"
      when "investment" then accountable_type == "Investment"
      when "loan" then accountable_type == "Loan"
      else !accountable_type.in?(%w[CreditCard Investment])
      end
    end

    def provider_account_snapshot_changed?(pluggy_account, account_data)
      pluggy_account.raw_payload.to_h.deep_stringify_keys != account_data.to_h.deep_stringify_keys
    end

    def upsert_provider_account!(_account_id, account_data)
      PluggyAccount.upsert_from_pluggy!(account_data, pluggy_item: item)
    end
end
