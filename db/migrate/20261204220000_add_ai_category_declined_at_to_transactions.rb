# When the AI last looked at an uncategorized transaction and chose not to set
# a category (no answer, or one below the confidence threshold). "Categorize
# with AI" skips those, so a second click doesn't pay for the same blank.
class AddAiCategoryDeclinedAtToTransactions < ActiveRecord::Migration[8.1]
  def change
    add_column :transactions, :ai_category_declined_at, :datetime
  end
end
