# frozen_string_literal: true

# One bank connected through Pluggy, with the credentials that read it.
class PluggyItem < ProviderItem
  include Encryptable, DestroyableLater, ProviderItemOwnable

  # The connector of data shared from the user's own Meu Pluggy account.
  MEU_PLUGGY_CONNECTOR_ID = 200

  # How an update of the bank's data ends when only the user can fix it: new
  # credentials, an MFA code, an action at the bank or a new consent
  # (docs.pluggy.ai/docs/item-lifecycle). Pluggy retries the other errors.
  USER_ACTION_EXECUTION_STATUSES = %w[
    INVALID_CREDENTIALS INVALID_CREDENTIALS_MFA USER_INPUT_TIMEOUT
    ACCOUNT_LOCKED ACCOUNT_NEEDS_ACTION ACCOUNT_CREDENTIALS_RESET
    USER_AUTHORIZATION_PENDING USER_AUTHORIZATION_NOT_GRANTED USER_AUTHORIZATION_REVOKED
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

  normalizes :pluggy_item_id, with: ->(value) { value.strip.presence }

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
    return :waiting_user_input if item["status"] == "WAITING_USER_INPUT"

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

  def pluggy_provider
    PluggyItem::Provider.new(self)
  end

  def credentials_configured?
    client_id.present? && client_secret.present?
  end
end
