# frozen_string_literal: true

module PluggyItemsHelper
  # Each account from the Pluggy API as a row to choose from.
  def pluggy_account_options(accounts)
    accounts.map do |account|
      data = account.with_indifferent_access
      metadata = [ "Pluggy", PluggyAccount.currency_for(data), t("pluggy_items.account_types.#{data[:type].to_s.downcase}", default: data[:type].to_s) ]

      ProviderItem::AccountSelectionComponent::Option.new(id: data[:id], name: PluggyAccount.name_for(data), metadata: metadata.compact_blank.join(" • "))
    end
  end

  # What each account starts as in the setup form.
  def pluggy_account_setup_defaults(pluggy_accounts)
    pluggy_accounts.to_h do |pluggy_account|
      [ pluggy_account.id, { account_type: pluggy_account.suggested_accountable_type, depository_subtype: pluggy_account.suggested_depository_subtype } ]
    end
  end
end
