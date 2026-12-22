# frozen_string_literal: true

# A bank account or credit card as Pluggy reports it, before and after it is
# linked to an account in Sure.
class PluggyAccount < ProviderAccount
  include CurrencyNormalizable, Encryptable

  # Pluggy reads Brazilian banks: an account without a currency is in reais.
  DEFAULT_CURRENCY = "BRL"

  if encryption_ready?
    encrypts :raw_payload
    encrypts :raw_transactions_payload
  end

  belongs_to :pluggy_item

  validates :account_id, presence: true, uniqueness: { scope: :pluggy_item_id }
  validates :name, :currency, presence: true

  # What ProviderItem::AccountFlow reads from an account in the API.
  def self.name_for(account_data)
    account_data.with_indifferent_access[:name].presence
  end

  def self.currency_for(account_data)
    account_data.with_indifferent_access[:currencyCode].presence || DEFAULT_CURRENCY
  end

  def self.default_accountable_attributes(_accountable_type)
    {}
  end

  # A loan's balance is negated to Sure's convention, as in Processor.
  def balance_for(accountable_type)
    accountable_type == "Loan" ? -super : super
  end

  def suggested_accountable_type
    account_type == "CREDIT" ? "CreditCard" : "Depository"
  end

  def suggested_depository_subtype
    return "" if account_type == "CREDIT"

    raw_payload.to_h["subtype"] == "SAVINGS_ACCOUNT" ? "savings" : "checking"
  end

  # Stores an account from the API, creating it the first time. It is looked
  # up within its connection only, so a bank connected again gets accounts of
  # its own instead of taking over the first connection's.
  def self.upsert_from_pluggy!(account_data, pluggy_item:, name: nil)
    account = pluggy_item.pluggy_accounts.find_or_initialize_by(account_id: account_data.with_indifferent_access[:id].to_s)
    account.update_from_pluggy!(account_data, name: name)
    account
  end

  # @param name [String, nil] replaces the name Pluggy reports, which stays in
  #   the raw payload
  def update_from_pluggy!(account_data, name: nil)
    data = account_data.with_indifferent_access

    update!(
      name: name.presence || data[:name],
      account_type: data[:type],
      currency: parse_currency(data[:currencyCode]) || DEFAULT_CURRENCY,
      current_balance: data[:balance],
      raw_payload: account_data
    )
  end
end
