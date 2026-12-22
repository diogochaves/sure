# frozen_string_literal: true

# One bank connected through Pluggy, with the credentials that read it.
class PluggyItem < ProviderItem
  include Provided, Encryptable, DestroyableLater, ProviderItemOwnable

  # The connector of data shared from the user's own Meu Pluggy account.
  MEU_PLUGGY_CONNECTOR_ID = 200

  # How an update of the bank's data ends when only the user can fix it: new
  # credentials, an MFA code, an action at the bank or a new consent
  # (docs.pluggy.ai/docs/item-lifecycle). Pluggy retries the other errors.
  USER_ACTION_EXECUTION_STATUSES = %w[
    INVALID_CREDENTIALS INVALID_CREDENTIALS_MFA USER_INPUT_TIMEOUT
    ACCOUNT_LOCKED ACCOUNT_NEEDS_ACTION ACCOUNT_CREDENTIALS_RESET
    USER_AUTHORIZATION_PENDING USER_AUTHORIZATION_NOT_GRANTED USER_AUTHORIZATION_REVOKED USER_AUTHORIZATION_EXPIRED
  ].freeze

  # One client id and secret reads every bank its Pluggy application
  # connected, so a member adding one could reach accounts that are not theirs.
  credential_scope :tenant_wide

  enum :status, { good: "good", requires_update: "requires_update" }, default: :good

  if encryption_ready?
    encrypts :client_id, deterministic: true
    encrypts :client_secret, deterministic: true
    encrypts :raw_payload
    encrypts :raw_institution_payload
  end

  # Item IDs are UUIDs, compared as text to tell whether one is connected.
  normalizes :pluggy_item_id, with: ->(value) { value.strip.downcase.presence }

  belongs_to :family
  has_many :pluggy_accounts, dependent: :destroy
  has_many :accounts, through: :pluggy_accounts

  validates :name, presence: true
  validates :client_id, :client_secret, presence: true, on: :create

  # Why the bank behind an item, as the API returns it, needs the user, or nil
  # while Pluggy can keep updating it. Pluggy still answers with what it read
  # last, so this does not fail the sync.
  def self.attention_reason(item)
    return :consent_expired if consent_ended?(item["consentExpiresAt"])
    return :login_error if item["status"] == "LOGIN_ERROR"
    return :waiting_user if item["status"].in?(%w[WAITING_USER_INPUT WAITING_USER_ACTION])

    :user_action_required if item["executionStatus"].in?(USER_ACTION_EXECUTION_STATUSES)
  end

  def self.consent_ended?(expires_at)
    Time.zone.parse(expires_at.to_s)&.past?
  rescue ArgumentError # a date that cannot be read
    false
  end
  private_class_method :consent_ended?

  # ProviderItem::Syncer calls this first.
  def import_latest_pluggy_data(sync_start_date: nil)
    raise I18n.t("pluggy_items.errors.provider_not_configured") unless credentials_configured?

    PluggyItem::Importer.new(self, sync_start_date: sync_start_date).import
  end

  # Then this, for the linked accounts the user has not disabled.
  def process_accounts
    pluggy_accounts.joins(:account).merge(Account.visible).map do |pluggy_account|
      PluggyAccount::Processor.new(pluggy_account).process
    end
  end

  # And this last, to work out each account's balances from its new entries.
  def schedule_account_syncs(parent_sync: nil, window_start_date: nil, window_end_date: nil)
    accounts.visible.map do |account|
      account.sync_later(parent_sync: parent_sync, window_start_date: window_start_date, window_end_date: window_end_date)
      { success: true }
    rescue => e
      DebugLogEntry.capture(
        category: "provider_sync_error", level: "error", message: "Pluggy account sync could not be scheduled", source: self.class.name,
        provider_key: "pluggy", family: family, account: account, metadata: { pluggy_item_id: id, error_class: e.class.name, error: e.message }
      )
      { success: false }
    end
  end

  # Marks the connection after Pluggy refused its credentials, unless the user
  # has replaced them since they were used.
  # @param used [Hash] the client id and secret the request was made with
  def credentials_refused!(used)
    with_lock { update!(status: :requires_update) if slice(:client_id, :client_secret) == used }
  end

  # Pluggy names an account after a legal entity or a product code ("Nu
  # Pagamentos S.A.", "ultraviolet-black"). It is named after its connection
  # and kind instead ("Nubank · Account"), with the end of its number when
  # there are several of a kind. Nil, for a kind Pluggy does not name, keeps
  # Pluggy's own name.
  def account_name_for(account_data, accounts_data)
    kind = self.class.account_kind(account_data)
    return if kind.nil?

    # In the family's language: a sync runs without a user's.
    label = I18n.t("pluggy_items.account_names.#{kind}", locale: family.locale.presence || I18n.default_locale)
    if accounts_data.many? { |other| self.class.account_kind(other) == kind }
      label = [ label, account_data["number"].to_s.gsub(/\D/, "").last(4).presence ].compact.join(" ")
    end
    "#{name} · #{label}"
  end

  def self.account_kind(account_data)
    case account_data["type"]
    when "CREDIT" then :card
    when "BANK" then account_data["subtype"] == "SAVINGS_ACCOUNT" ? :savings : :checking
    end
  end

  def credentials_configured?
    client_id.present? && client_secret.present?
  end
end
