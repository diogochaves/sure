# frozen_string_literal: true

class CreatePluggyItemsAndAccounts < ActiveRecord::Migration[8.1]
  def change
    create_table :pluggy_items, id: :uuid do |t|
      t.references :family, null: false, foreign_key: true, type: :uuid
      # The user who connected it. Kept, without an owner, when they leave.
      t.references :owner, foreign_key: { to_table: :users, on_delete: :nullify }, type: :uuid
      t.string :name, null: false

      # Pluggy's id for the bank connection, and the credentials that read it.
      t.string :pluggy_item_id
      t.string :client_id
      t.string :client_secret

      t.string :status, null: false, default: "good"
      t.boolean :scheduled_for_deletion, null: false, default: false
      t.boolean :pending_account_setup, null: false, default: false

      t.string :institution_name
      t.string :institution_domain
      t.string :institution_url
      t.string :institution_color

      t.jsonb :raw_payload
      t.jsonb :raw_institution_payload

      t.timestamps
    end

    create_table :pluggy_accounts, id: :uuid do |t|
      t.references :pluggy_item, null: false, foreign_key: true, type: :uuid, index: false
      # Pluggy's id for the account.
      t.string :account_id, null: false
      t.string :name, null: false
      t.string :account_type
      t.string :currency, null: false
      t.decimal :current_balance, precision: 19, scale: 4

      t.jsonb :raw_payload
      t.jsonb :raw_transactions_payload

      t.timestamps

      # Per connection, not global: a bank connected again brings the same
      # accounts under another connection.
      t.index [ :pluggy_item_id, :account_id ], unique: true, name: "index_pluggy_accounts_on_item_and_account_id"
    end
  end
end
