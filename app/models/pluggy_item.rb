# frozen_string_literal: true

# One bank connected through Pluggy, with the credentials that read it.
class PluggyItem < ProviderItem
  include Encryptable, DestroyableLater, ProviderItemOwnable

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

  def credentials_configured?
    client_id.present? && client_secret.present?
  end
end
