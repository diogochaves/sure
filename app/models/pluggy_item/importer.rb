# frozen_string_literal: true

# Reads a connection from Pluggy and keeps what it answers: one PluggyAccount
# per account and, for those linked to an account in Sure, their raw
# transactions. Turning those into entries is a later step.
class PluggyItem::Importer
  # How far before an account's last complete read its transactions are read
  # again. A card purchase can change until its bill closes.
  TRANSACTIONS_LOOKBACK = 60.days
  # Kept between the clocks of two reads when asking for new rows by when
  # Pluggy stored them.
  CREATED_AT_MARGIN = 1.day

  # The connection was given another Item ID while this one was being read.
  class ItemChanged < StandardError; end

  # @param sync_start_date [Date, nil] reads every account from this day on,
  #   when that is earlier than where its own read would start
  def initialize(pluggy_item, pluggy_provider: pluggy_item.pluggy_provider(retries: true), sync_start_date: nil)
    @pluggy_item = pluggy_item
    @pluggy_provider = pluggy_provider
    @sync_start_date = sync_start_date
    @upstream_item_id = pluggy_item.pluggy_item_id
    @credentials = pluggy_item.slice(:client_id, :client_secret)
  end

  # @return [Hash] in the shape ProviderItem::Syncer reads: `success`, and how
  #   many accounts failed
  def import
    item = pluggy_provider.get_item
    accounts_data = pluggy_provider.get_accounts
    attention_reason = PluggyItem.attention_reason(item)
    save_item!(item, accounts_data)

    saved, failed = accounts_data.partition { |account_data| save_account(account_data, accounts_data) }
    set_aside_unlisted_accounts(accounts_data, attention_reason)
    transactions_failed = read_transactions(saved.map { |data| data["id"].to_s }, as_of: transactions_updated_at(item))
    record_login_status!(item, attention_reason)

    { success: failed.empty? && transactions_failed.zero?, accounts: accounts_data.size, accounts_failed: failed.size, transactions_failed: transactions_failed }
  rescue ItemChanged
    { success: false, error: I18n.t("pluggy_items.errors.item_changed") }
  rescue Provider::Pluggy::AuthenticationError
    pluggy_item.credentials_refused!(@credentials)
    raise
  end

  private

    attr_reader :pluggy_item, :pluggy_provider, :sync_start_date

    # What was read belongs to the Item ID it was read with. Another one saved
    # since then is another bank's, and gets none of it.
    def while_same_item
      pluggy_item.with_lock do
        raise ItemChanged if pluggy_item.pluggy_item_id != @upstream_item_id

        yield
      end
    end

    def save_item!(item, accounts_data)
      connector = item["connector"] || {}
      while_same_item do
        pluggy_item.update!(raw_payload: accounts_data, raw_institution_payload: connector, **institution_attributes(connector))
        pluggy_item.name_after_institution!
      end
    end

    # One account that fails does not stop the others.
    # @return [Boolean] whether it was saved
    def save_account(account_data, accounts_data)
      while_same_item do
        PluggyAccount.upsert_from_pluggy!(account_data, pluggy_item: pluggy_item, name: pluggy_item.account_name_for(account_data, accounts_data))
      end
      true
    rescue ItemChanged
      raise
    rescue => e
      log("warn", "Pluggy account #{account_data["id"]} could not be saved", error_class: e.class.name, error: e.message)
      false
    end

    # An account Pluggy stopped listing (closed, or shared again under a new
    # id) is deleted unless it is linked: that one keeps its history, and loses
    # its balance, so an old one is never taken for this sync's. An empty list
    # is not proof, since an expired consent answers with one; neither is a
    # login that needs the user.
    def set_aside_unlisted_accounts(accounts_data, attention_reason)
      kept = while_same_item do
        unlisted = pluggy_item.pluggy_accounts.includes(:account_provider).where.not(account_id: accounts_data.map { |data| data["id"].to_s })
        linked, unlinked = unlisted.partition(&:account_provider)
        unlinked.each(&:destroy!) if accounts_data.any? && attention_reason.nil?
        # Said once: the balance is gone the next time.
        linked.select(&:current_balance).each { |pluggy_account| pluggy_account.update!(current_balance: nil) }
      end
      return if attention_reason

      kept.each do |pluggy_account|
        log("warn", "Pluggy no longer lists linked account #{pluggy_account.id}; keeping it",
            account_provider: pluggy_account.account_provider, pluggy_account_id: pluggy_account.id)
      end
    end

    # Reads the transactions of the listed accounts that are linked and not
    # disabled. One linked after this gets its history on the next sync. An
    # account that is not read, or whose read fails, is left without a
    # snapshot, so an old one is never taken for this sync's.
    # @return [Integer] how many accounts could not be read
    def read_transactions(listed_ids, as_of:)
      linked = pluggy_item.pluggy_accounts.joins(:account).merge(Account.visible)
      while_same_item do
        pluggy_item.pluggy_accounts.update_all(raw_transactions_payload: nil)
        # One that is not read any more is not late either.
        pluggy_item.pluggy_accounts.where.not(id: linked.select(:id)).update_all(transactions_as_of: nil)
      end
      linked.where(account_id: listed_ids).count { |pluggy_account| !read_account_transactions(pluggy_account, as_of) }
    end

    # Refused credentials are the whole connection's, and stop the import.
    def read_account_transactions(pluggy_account, as_of)
      window_start = transactions_date_from(pluggy_account)
      transactions = pluggy_provider.get_account_transactions(account_id: pluggy_account.account_id, date_from: window_start)
      transactions += late_transactions(pluggy_account) if window_start
      transactions = transactions.uniq { |row| row["id"] }

      while_same_item do
        pluggy_account.update!(raw_transactions_payload: transactions, transactions_as_of: as_of,
                               # How far back a whole history goes is up to
                               # Pluggy. The days any read covers are certain.
                               transactions_window_start: window_start || Date.current - TRANSACTIONS_LOOKBACK)
      end
      true
    rescue Provider::Pluggy::AuthenticationError, ItemChanged
      raise
    rescue => e
      log("warn", "Transactions of Pluggy account #{pluggy_account.id} could not be read", account_provider: pluggy_account.account_provider,
          pluggy_account_id: pluggy_account.id, error_class: e.class.name, error: e.message)
      false
    end

    # A bank can report a transaction months after its day: an installment
    # comes when its bill closes, dated on the purchase. Asking by date alone
    # would never return it.
    def late_transactions(pluggy_account)
      pluggy_provider.get_account_transactions(account_id: pluggy_account.account_id, created_from: pluggy_account.transactions_synced_at - CREATED_AT_MARGIN)
    end

    # Shortly before the account was last read and booked in full. That is kept
    # per account, since a sync can finish while one account fails. With
    # nothing of it booked yet, nil: the whole history is read.
    def transactions_date_from(pluggy_account)
      synced_at = pluggy_account.transactions_synced_at
      return if synced_at.nil? || pluggy_account.booked_entries.none?

      [ synced_at.to_date - TRANSACTIONS_LOOKBACK, sync_start_date&.to_date ].compact.min
    end

    # When Pluggy last read the bank's transactions. While a bank cannot be
    # updated, Pluggy goes on answering with what it had, and what is missing
    # comes later: the next reads have to start from here, not from today.
    def transactions_updated_at(item)
      updated_at = time_from(item.dig("statusDetail", "transactions", "lastUpdatedAt")) || time_from(item["lastUpdatedAt"])
      [ updated_at, Time.current ].compact.min
    end

    # Logged when the connection starts to need the user, not on every sync
    # while it does.
    def record_login_status!(item, attention_reason)
      while_same_item do
        pluggy_item.update!(
          status: attention_reason ? :requires_update : :good,
          consent_expires_at: time_from(item["consentExpiresAt"]),
          upstream_updated_at: time_from(item["lastUpdatedAt"])
        )
      end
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
