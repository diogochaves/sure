# The redemption terms of one position (a security in an account): maturity,
# lock-up, what it would pay out if redeemed today, and the user's liquidity
# override. Holdings are snapshotted per date and rebuilt by the materializer,
# so terms that describe the position, not a day, live beside them.
class CreateHoldingTerms < ActiveRecord::Migration[8.1]
  def change
    create_table :holding_terms, id: :uuid do |t|
      t.references :account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :security, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.date :maturity_date
      t.date :locked_until
      t.decimal :net_redeemable_amount, precision: 19, scale: 4
      t.date :net_redeemable_on
      t.string :currency
      t.string :rate_index
      t.decimal :rate_index_percent, precision: 10, scale: 4
      t.decimal :fixed_annual_rate, precision: 10, scale: 4
      t.boolean :tax_exempt
      t.string :liquidity_override
      t.string :source
      t.timestamps
    end

    add_index :holding_terms, %i[account_id security_id], unique: true
    add_check_constraint :holding_terms, "liquidity_override IN ('daily', 'at_maturity')", name: "holding_terms_liquidity_override_valid"
  end
end
