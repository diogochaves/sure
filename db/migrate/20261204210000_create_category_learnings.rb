# One "learn from my corrections" analysis: the AI's proposals for turning the
# categories a user chose by hand into rules and household notes, and what the
# user did with each.
class CreateCategoryLearnings < ActiveRecord::Migration[8.1]
  def change
    create_table :category_learnings, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: false
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :status, null: false, default: "pending"
      t.datetime :corrections_since
      t.datetime :corrections_until, null: false
      t.integer :corrections_count, null: false, default: 0
      t.jsonb :proposals, null: false, default: []
      t.string :error
      t.timestamps
    end
    add_index :category_learnings, [ :family_id, :created_at ]
  end
end
