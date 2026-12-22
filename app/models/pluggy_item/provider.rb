# frozen_string_literal: true

# The API calls of one connection, made with its own Item ID and credentials.
class PluggyItem::Provider
  def initialize(pluggy_item)
    @pluggy_item = pluggy_item
  end

  def get_item
    ::Provider::Pluggy.get_item(item_id:, **credentials)
  end

  def get_accounts
    ::Provider::Pluggy.get_accounts(item_id:, **credentials)
  end

  def get_account_transactions(account_id:, date_from: nil)
    ::Provider::Pluggy.get_account_transactions(account_id:, date_from:, **credentials)
  end

  def connect_token
    ::Provider::Pluggy.connect_token(client_user_id: pluggy_item.client_user_id, **credentials)
  end

  private

    attr_reader :pluggy_item

    def item_id
      pluggy_item.pluggy_item_id
    end

    def credentials
      { client_id: pluggy_item.client_id, client_secret: pluggy_item.client_secret }
    end
end
