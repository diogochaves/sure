class AddTransactionsReadWindowToPluggyAccounts < ActiveRecord::Migration[8.1]
  def change
    change_table :pluggy_accounts, bulk: true do |t|
      # What raw_transactions_payload holds: every transaction dated from this
      # day on, as Pluggy had them at this moment.
      t.date :transactions_window_start
      t.datetime :transactions_as_of
    end
  end
end
