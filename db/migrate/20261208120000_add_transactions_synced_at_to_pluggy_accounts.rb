class AddTransactionsSyncedAtToPluggyAccounts < ActiveRecord::Migration[8.1]
  def change
    # When the account's transactions were last read and booked in full.
    add_column :pluggy_accounts, :transactions_synced_at, :datetime
  end
end
