# frozen_string_literal: true

module PluggyTestHelper
  def create_pluggy_item(**attributes)
    PluggyItem.create!({ family: families(:dylan_family), name: "Nubank", client_id: "c", client_secret: "s", pluggy_item_id: "item-1" }.merge(attributes))
  end

  # A bank account; pass account_type: "CREDIT" for a card.
  def create_pluggy_account(pluggy_item: create_pluggy_item, **attributes)
    pluggy_item.pluggy_accounts.create!({ account_id: "pa-1", name: "Conta", account_type: "BANK", currency: "BRL" }.merge(attributes))
  end

  # Links the account to a new one in Sure, and returns that one.
  def link_pluggy_account(pluggy_account, accountable: Depository.new)
    account = pluggy_account.pluggy_item.family.accounts.create!(name: pluggy_account.name, balance: 0, currency: "BRL", accountable: accountable)
    AccountProvider.create!(account: account, provider: pluggy_account)
    pluggy_account.reload
    account
  end
end
