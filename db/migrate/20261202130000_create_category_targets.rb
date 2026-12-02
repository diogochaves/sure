# A savings target on a budget category ("R$ 700 by Feb 2027"). It lives on
# the category rather than on a month's budget row, so it persists across
# months; each budget month derives what to set aside from it.
class CreateCategoryTargets < ActiveRecord::Migration[8.1]
  def change
    create_table :category_targets, id: :uuid do |t|
      t.references :category, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: { unique: true }
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.string :currency, null: false
      t.date :target_date, null: false
      t.integer :repeat_every_months
      t.timestamps
    end

    add_check_constraint :category_targets, "amount > 0", name: "category_targets_amount_positive"
    add_check_constraint :category_targets, "repeat_every_months IS NULL OR repeat_every_months > 0",
                         name: "category_targets_repeat_positive"
  end
end
