# Up to when the family's own category choices have been turned into rules or
# household notes ("learn from my corrections"); the next analysis starts here.
class AddAiCorrectionsAnalyzedAtToFamilies < ActiveRecord::Migration[8.1]
  def change
    add_column :families, :ai_corrections_analyzed_at, :datetime
  end
end
