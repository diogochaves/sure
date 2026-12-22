# frozen_string_literal: true

# Reads a connection from Pluggy and keeps what it answers: one PluggyAccount
# per account, each with its raw transactions. Turning those into entries is a
# later step, for the accounts linked to one in Sure.
class PluggyItem::Importer
  # How far before an account's last complete read its transactions are read
  # again. A card purchase can change until its bill closes.
  TRANSACTIONS_LOOKBACK = 60.days

  # @param sync_start_date [Date, nil] reads every account from this day on
  def initialize(pluggy_item, pluggy_provider: pluggy_item.pluggy_provider, sync_start_date: nil)
    @pluggy_item = pluggy_item
    @pluggy_provider = pluggy_provider
    @sync_start_date = sync_start_date
  end

  # @return [Hash] in the shape ProviderItem::Syncer reads: `success`, and how
  #   many accounts failed
  def import
    item = pluggy_provider.get_item
    accounts_data = pluggy_provider.get_accounts
    save_item!(item, accounts_data)

    # An account that Pluggy left out, or whose read fails below, is left
    # without a snapshot, so an old one is never taken for this sync's. The
    # same goes for the balance, which each account listed gets again.
    pluggy_item.pluggy_accounts.update_all(raw_transactions_payload: nil, current_balance: nil)
    failed = accounts_data.count { |account_data| !import_account(account_data, accounts_data) }

    attention_reason = PluggyItem.attention_reason(item)
    prune_accounts_no_longer_reported(accounts_data) unless attention_reason
    record_login_status!(item, attention_reason)

    { success: failed.zero?, accounts: accounts_data.size, accounts_failed: failed }
  rescue Provider::Pluggy::AuthenticationError => e
    pluggy_item.update!(status: :requires_update)
    log("error", "Pluggy refused the credentials of connection #{pluggy_item.id}", error_class: e.class.name, error: e.message)
    raise
  end

  # Pluggy names an account after a legal entity or a product code ("Nu
  # Pagamentos S.A.", "ultraviolet-black"). It is named after its connection
  # and kind instead ("Nubank · Account"), with the end of its number when
  # there are several of a kind. Nil, for a kind Pluggy does not name, keeps
  # Pluggy's own name. Setting up accounts names them the same way.
  def account_name(account_data, accounts_data)
    kind = account_kind(account_data)
    return if kind.nil?

    # In the family's language: a sync runs without a user's.
    label = I18n.t("pluggy_items.account_names.#{kind}", locale: pluggy_item.family.locale.presence || I18n.default_locale)
    if accounts_data.many? { |other| account_kind(other) == kind }
      label = [ label, account_data["number"].to_s.gsub(/\D/, "").last(4).presence ].compact.join(" ")
    end
    "#{pluggy_item.name} · #{label}"
  end

  private

    attr_reader :pluggy_item, :pluggy_provider, :sync_start_date

    def save_item!(item, accounts_data)
      connector = item["connector"] || {}
      pluggy_item.update!(raw_payload: accounts_data, raw_institution_payload: connector, **institution_attributes(connector))
      pluggy_item.name_after_institution!
    end

    # One account that fails does not stop the others. Refused credentials
    # do, since they are the whole connection's.
    # @return [Boolean] whether the account and its transactions were read
    def import_account(account_data, accounts_data)
      pluggy_account = PluggyAccount.upsert_from_pluggy!(account_data, pluggy_item: pluggy_item, name: account_name(account_data, accounts_data))
      transactions = pluggy_provider.get_account_transactions(account_id: account_data["id"], date_from: transactions_date_from(pluggy_account))
      pluggy_account.update!(raw_transactions_payload: transactions)
      true
    rescue Provider::Pluggy::AuthenticationError
      raise
    rescue => e
      log("warn", "Pluggy account #{account_data["id"]} could not be read", account_provider: pluggy_account&.account_provider,
          pluggy_account_id: pluggy_account&.id, error_class: e.class.name, error: e.message)
      false
    end

    # The sync's own start when it has one, else shortly before the account
    # was last read and booked in full. That is kept per account, since a sync
    # can finish while one account fails. With nothing booked yet, the whole
    # history is read: the snapshot is all that linking the account will book.
    def transactions_date_from(pluggy_account)
      return sync_start_date.to_date if sync_start_date.present?

      synced_at = pluggy_account.transactions_synced_at
      account = pluggy_account.current_account
      return if synced_at.nil? || account.nil? || account.entries.where(source: "pluggy").none?

      synced_at.to_date - TRANSACTIONS_LOOKBACK
    end

    def account_kind(account_data)
      case account_data["type"]
      when "CREDIT" then :card
      when "BANK" then account_data["subtype"] == "SAVINGS_ACCOUNT" ? :savings : :checking
      end
    end

    # An account Pluggy stopped listing (closed, or shared again under a new
    # id) is deleted unless it is linked: that one keeps its history. An empty
    # list is not proof, since an expired consent answers with one; neither is
    # a login that needs the user.
    def prune_accounts_no_longer_reported(accounts_data)
      return if accounts_data.empty?

      missing = pluggy_item.pluggy_accounts.includes(:account_provider).where.not(account_id: accounts_data.map { |data| data["id"].to_s })
      missing.each do |pluggy_account|
        next pluggy_account.destroy! if pluggy_account.account_provider.nil?

        log("warn", "Pluggy no longer lists linked account #{pluggy_account.id}; keeping it",
            account_provider: pluggy_account.account_provider, pluggy_account_id: pluggy_account.id)
      end
    end

    # Logged when the connection starts to need the user, not on every sync
    # while it does.
    def record_login_status!(item, attention_reason)
      pluggy_item.update!(
        status: attention_reason ? :requires_update : :good,
        consent_expires_at: time_from(item["consentExpiresAt"]),
        upstream_updated_at: time_from(item["lastUpdatedAt"])
      )
      return unless attention_reason && pluggy_item.saved_change_to_status?

      log("warn", "Pluggy connection #{pluggy_item.id} needs the user (#{attention_reason})", reason: attention_reason,
          item_status: item["status"], execution_status: item["executionStatus"],
          error_code: item.dig("error", "code"), consent_expires_at: item["consentExpiresAt"])
    end

    def time_from(value)
      Time.zone.parse(value.to_s)
    rescue ArgumentError # a date that cannot be read
      nil
    end

    # Pluggy's connector is the bank, except for data shared from Meu Pluggy:
    # there it is Meu Pluggy itself, which says nothing about the bank.
    def institution_attributes(connector)
      connector = {} if connector["id"].to_i == PluggyItem::MEU_PLUGGY_CONNECTOR_ID
      color = connector["primaryColor"].to_s.delete_prefix("#").presence

      {
        institution_name: connector["name"],
        institution_url: connector["institutionUrl"].presence,
        institution_domain: hostname(connector["institutionUrl"]),
        institution_color: color && "##{color}"
      }
    end

    def hostname(url)
      URI.parse(url.to_s).host&.delete_prefix("www.")
    rescue URI::InvalidURIError
      nil
    end

    def log(level, message, account_provider: nil, **metadata)
      DebugLogEntry.capture(
        category: "provider_sync_error", level: level, message: message, source: self.class.name, provider_key: "pluggy",
        family: pluggy_item.family, account_provider: account_provider, metadata: { pluggy_item_id: pluggy_item.id, **metadata }
      )
    end
end
