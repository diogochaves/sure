# Fork-only: Pluggy accounts (pluggy_credentials) give way to each connection
# carrying its own credentials and an owner, as upstream's Pluggy does.
# Connections already hold copies of their account's credentials; any that
# lack them get the stored ciphertext copied, as CreatePluggyCredentials did.
# pluggy_credentials records no user, so each connection's owner becomes its
# family's earliest admin. Irreversible: restore a backup to go back.
class FoldPluggyCredentialsIntoConnections < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      UPDATE pluggy_items
      SET client_id = pluggy_credentials.client_id,
          client_secret = pluggy_credentials.client_secret
      FROM pluggy_credentials
      WHERE pluggy_items.pluggy_credential_id = pluggy_credentials.id
        AND (pluggy_items.client_id IS NULL OR pluggy_items.client_id = ''
             OR pluggy_items.client_secret IS NULL OR pluggy_items.client_secret = '')
    SQL

    execute <<~SQL
      UPDATE pluggy_items
      SET owner_id = (
        SELECT users.id FROM users
        WHERE users.family_id = pluggy_items.family_id
          AND users.role IN ('admin', 'super_admin')
        ORDER BY users.created_at
        LIMIT 1
      )
      WHERE owner_id IS NULL
    SQL

    remove_reference :pluggy_items, :pluggy_credential, foreign_key: true
    drop_table :pluggy_credentials
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
