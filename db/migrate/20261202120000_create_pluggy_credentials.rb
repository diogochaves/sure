# A Pluggy account (one client id and secret) owns many connections, one per
# bank. Existing connections are grouped by the credentials they already carry;
# deterministic encryption makes equal credentials equal ciphertexts, so the
# columns are copied as stored, without decrypting them here.
class CreatePluggyCredentials < ActiveRecord::Migration[8.1]
  def up
    create_table :pluggy_credentials, id: :uuid do |t|
      t.references :family, null: false, foreign_key: true, type: :uuid
      t.string :name, null: false
      t.string :client_id
      t.string :client_secret
      t.timestamps
    end

    add_reference :pluggy_items, :pluggy_credential, type: :uuid, foreign_key: { on_delete: :nullify }

    execute <<~SQL
      INSERT INTO pluggy_credentials (family_id, name, client_id, client_secret, created_at, updated_at)
      SELECT DISTINCT ON (family_id, client_id) family_id, 'Pluggy', client_id, client_secret, created_at, NOW()
      FROM pluggy_items
      WHERE client_id IS NOT NULL AND client_id <> ''
      ORDER BY family_id, client_id, updated_at DESC
    SQL

    execute <<~SQL
      UPDATE pluggy_items
      SET pluggy_credential_id = pluggy_credentials.id
      FROM pluggy_credentials
      WHERE pluggy_credentials.family_id = pluggy_items.family_id
        AND pluggy_credentials.client_id = pluggy_items.client_id
    SQL

    # Credentials-only rows were the old way to store an account before its
    # first connection; the account record replaces them.
    execute <<~SQL
      DELETE FROM pluggy_items
      WHERE (pluggy_item_id IS NULL OR pluggy_item_id = '')
        AND NOT EXISTS (SELECT 1 FROM pluggy_accounts WHERE pluggy_accounts.pluggy_item_id = pluggy_items.id)
    SQL
  end

  def down
    remove_reference :pluggy_items, :pluggy_credential, foreign_key: true
    drop_table :pluggy_credentials
  end
end
