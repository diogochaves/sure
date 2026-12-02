# frozen_string_literal: true

# A Pluggy account: the client id and secret of one application in the Pluggy
# dashboard. Its connections (PluggyItem, one per bank) carry a copy of these
# credentials, which the sync path reads, so changing them here rewrites every
# connection.
class PluggyCredential < ApplicationRecord
  include Encryptable

  if encryption_ready?
    encrypts :client_id, deterministic: true
    encrypts :client_secret, deterministic: true
  end

  belongs_to :family
  has_many :pluggy_items, dependent: :nullify

  validates :name, :client_id, :client_secret, presence: true

  after_update :copy_credentials_to_connections, if: -> { saved_change_to_client_id? || saved_change_to_client_secret? }

  scope :ordered, -> { order(:created_at) }

  def connections
    pluggy_items.active.order(:created_at)
  end

  def build_connection(name:, pluggy_item_id:)
    pluggy_items.build(
      family: family,
      name: name.presence || I18n.t("pluggy_credentials.default_connection_name"),
      pluggy_item_id: pluggy_item_id,
      client_id: client_id,
      client_secret: client_secret
    )
  end

  # Removes the account and schedules its connections for removal.
  def destroy_with_connections!
    transaction do
      pluggy_items.each(&:destroy_later)
      destroy!
    end
  end

  # Asks Pluggy for an API key with these credentials.
  def credentials_valid?
    Provider::Pluggy.api_key(client_id: client_id, client_secret: client_secret, force: true)
    true
  rescue Provider::Pluggy::Error
    false
  end

  def client_user_id
    "pluggy_#{family_id}"
  end

  def connect_token(item_id: nil)
    Provider::Pluggy.connect_token(
      client_id: client_id,
      client_secret: client_secret,
      client_user_id: client_user_id,
      webhook_url: ENV["PLUGGY_WEBHOOK_URL"].presence,
      redirect_url: ENV["PLUGGY_REDIRECT_URL"].presence || "sureapp://oauth/callback",
      item_id: item_id
    )
  end

  private

    def copy_credentials_to_connections
      pluggy_items.find_each do |item|
        item.update!(client_id: client_id, client_secret: client_secret)
      end
    end
end
