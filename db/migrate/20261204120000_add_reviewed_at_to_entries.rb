# When the user reviewed a transaction, as YNAB's "approve": imported rows
# arrive unreviewed and stay in the review queue, whatever rules or AI did to
# them, until the user marks them. Rows that already exist count as reviewed,
# so turning this on does not flood the queue with the whole history.
class AddReviewedAtToEntries < ActiveRecord::Migration[8.1]
  def up
    add_column :entries, :reviewed_at, :datetime
    add_index :entries, :account_id, name: "index_entries_on_account_id_unreviewed",
              where: "reviewed_at IS NULL AND entryable_type = 'Transaction'"

    execute <<~SQL
      UPDATE entries SET reviewed_at = created_at WHERE entryable_type = 'Transaction'
    SQL
  end

  def down
    remove_index :entries, name: "index_entries_on_account_id_unreviewed"
    remove_column :entries, :reviewed_at
  end
end
