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

  # How close the end of a consent, and how long without an update of the
  # bank's data, warns the user. Pluggy updates a bank about once a day.
  CONSENT_WARNING_WINDOW = 14.days
  UPSTREAM_STALE_AFTER = 3.days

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

  # The user's connection the add form copies the client id and secret from.
  attr_accessor :credentials_from

  # Item IDs are UUIDs, compared as text to tell whether one is connected.
  normalizes :pluggy_item_id, with: ->(value) { value.strip.downcase.presence }

  before_update :forget_connector, if: :will_save_change_to_pluggy_item_id?

  # For a connection deleted with its family, which goes whatever Pluggy
  # answers. After PluggyItemsController#destroy there is nothing left to delete.
  before_destroy :delete_upstream_item

  belongs_to :family
  has_one_attached :logo, dependent: :purge_later
  has_many :pluggy_accounts, dependent: :destroy
  has_many :accounts, through: :pluggy_accounts

  validates :name, presence: true
  validates :client_id, :client_secret, presence: true, on: :create

  scope :active, -> { where(scheduled_for_deletion: false) }
  scope :syncable, -> { active }
  scope :ordered, -> { order(created_at: :desc) }
  scope :with_credentials, -> { where.not(client_id: [ nil, *BLANK_TOKEN_SENTINELS ]).where.not(client_secret: [ nil, *BLANK_TOKEN_SENTINELS ]) }
  # A user may reuse the credentials of the connections they own, not of
  # another member's.
  scope :credential_sources_for, ->(user) { active.with_credentials.owned_by(user) }

  # The family's connection with this id or, without one, its only connection.
  def self.resolve_for(family:, pluggy_item_id: nil)
    items = family.pluggy_items.active.with_credentials
    return items.find_by(id: pluggy_item_id) if pluggy_item_id.present?

    items.first if items.one?
  end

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
      log_error("error", "Pluggy account sync could not be scheduled", account: account, error_class: e.class.name, error: e.message)
      { success: false }
    end
  end

  # Why this connection's Item ID cannot be used with its credentials, as a
  # key under pluggy_items.errors, or nil when it can.
  def upstream_item_problem
    return :item_id_required if pluggy_item_id.blank?
    return :credentials_required unless credentials_configured?
    return :item_already_connected if connected_elsewhere?

    item = pluggy_provider.get_item
    # One connected before keeps its owner's id, even in another family.
    return if persisted? && !pluggy_item_id_changed?

    owns_upstream_item?(item) ? nil : :item_not_owned
  rescue Provider::Pluggy::Error => e
    case e.error_type
    when :client_secret_expired then :client_secret_expired
    when :unauthorized then :invalid_credentials
    # Pluggy answers an Item ID that is not a UUID with a bad request.
    when :not_found, :bad_request then :item_not_found
    else
      log_error("warn", "Pluggy could not check an Item ID", error_type: e.error_type)
      e.error_type == :access_forbidden ? :access_forbidden : :pluggy_unreachable
    end
  end

  # Whether Pluggy Connect can log in to this connection's bank again. A Meu
  # Pluggy item is renewed in Meu Pluggy instead. Unknown, and so false, until
  # the first sync has read the item.
  def reconnectable?
    connector_id.present? && !from_meu_pluggy?
  end

  # Deletes at Pluggy an item Pluggy Connect created. One from Meu Pluggy
  # belongs to the user's own account there, and stays: nothing is asked
  # about it. For any other, Pluggy is asked first, since the item may not have
  # been read yet.
  # @return [Symbol] :done, also when there is nothing to delete; :refused when
  #   Pluggy does not accept the credentials, so trying again would not help;
  #   :unreachable for anything else
  def delete_upstream_item
    return :done if from_meu_pluggy? || pluggy_item_id.blank?
    return :refused unless credentials_configured?

    pluggy_provider.delete_item unless pluggy_provider.get_item.dig(:connector, :id).to_i == MEU_PLUGGY_CONNECTOR_ID
    :done
  rescue Provider::Pluggy::Error => e
    return :done if e.error_type == :not_found

    log_error("warn", "Could not delete a connection's item at Pluggy", error_type: e.error_type)
    e.error_type.in?(%i[unauthorized client_secret_expired]) ? :refused : :unreachable
  end

  # Two connections to one item would bring every transaction twice.
  def connected_elsewhere?
    family.pluggy_items.active.where(pluggy_item_id: pluggy_item_id).where.not(id: id).exists?
  end

  # An item from Meu Pluggy names no user, and only the owner of these
  # credentials can create one. Any other item has to carry this family's id,
  # since an application can hold the banks of many people.
  def owns_upstream_item?(item)
    return item[:clientUserId] == client_user_id if item[:clientUserId].present?

    item.dig(:connector, :id).to_i == MEU_PLUGGY_CONNECTOR_ID
  end

  def client_user_id
    "pluggy_#{family_id}"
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

  # What the user should act on soon while the data still arrives, or nil.
  # `date` and `count` (days) go in the texts under pluggy_item.warnings.
  # A bank can stop being updated while Pluggy keeps answering with what it
  # read last, so only the time of that update tells.
  # @return [Hash, nil] { code:, count:, date: }
  def connection_warning
    return if requires_update?

    if consent_expires_at&.between?(Time.current, CONSENT_WARNING_WINDOW.from_now)
      { code: :consent_expiring, count: ((consent_expires_at - Time.current) / 1.day).ceil, date: I18n.l(consent_expires_at.to_date, format: :long) }
    elsif upstream_updated_at&.before?(UPSTREAM_STALE_AFTER.ago)
      { code: :upstream_stale, count: ((Time.current - upstream_updated_at) / 1.day).floor }
    elsif accounts_as_of&.before?(UPSTREAM_STALE_AFTER.ago)
      { code: :accounts_stale, count: ((Time.current - accounts_as_of) / 1.day).floor }
    end
  end

  # When the linked account that is furthest behind was last read. Pluggy can
  # update a bank and leave some of it out: an account it no longer lists, or
  # transactions the bank did not send.
  def accounts_as_of
    pluggy_accounts.loaded? ? pluggy_accounts.filter_map(&:transactions_as_of).min : pluggy_accounts.minimum(:transactions_as_of)
  end

  # A connection left with the default name takes its bank's. One the user
  # named keeps it.
  def name_after_institution!
    default_names = I18n.available_locales.map { |locale| I18n.t("pluggy_items.default_connection_name", locale: locale, default: "") }
    update!(name: institution_name) if institution_name.present? && name.in?(default_names)
  end

  def credentials_update_required?
    requires_update?
  end

  def total_accounts_count
    pluggy_accounts.count
  end

  def linked_accounts_count
    pluggy_accounts.joins(:account_provider).count
  end

  def unlinked_accounts_count
    pluggy_accounts.where.missing(:account_provider).count
  end

  def sync_status_summary
    linked = linked_accounts_count
    unlinked = unlinked_accounts_count
    return I18n.t("pluggy_items.sync_status.no_accounts") if linked + unlinked == 0
    return I18n.t("pluggy_items.sync_status.synced", count: linked) if unlinked == 0

    I18n.t("pluggy_items.sync_status.synced_with_setup", linked: linked, unlinked: unlinked)
  end

  def institution_display_name
    institution_name.presence || name
  end

  # A connection is one bank.
  def connected_institutions
    [ institution_display_name ]
  end

  # Pluggy does not name the bank of a Meu Pluggy connection.
  def institution_summary
    institution_name
  end

  def credentials_configured?
    client_id.present? && client_secret.present?
  end

  private

    # The connector the last sync read.
    def connector_id
      raw_institution_payload.to_h["id"]&.to_i
    end

    def from_meu_pluggy?
      connector_id == MEU_PLUGGY_CONNECTOR_ID
    end

    # Another Item ID can be another bank's, or not from Meu Pluggy. Written
    # even when it was loaded empty: a sync may have filled it since.
    def forget_connector
      raw_institution_payload_will_change!
      self.raw_institution_payload = nil
    end

    def log_error(level, message, account: nil, **metadata)
      DebugLogEntry.capture(
        category: "provider_sync_error", level: level, message: message, source: self.class.name, provider_key: "pluggy",
        family: family, account: account, metadata: { pluggy_item_id: id, **metadata }
      )
    end
end
