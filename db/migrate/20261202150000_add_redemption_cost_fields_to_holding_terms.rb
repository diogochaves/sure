# What a fixed-income position cost and has earned, and when it was bought,
# so the cost of redeeming it today and its income-tax bracket can be shown.
class AddRedemptionCostFieldsToHoldingTerms < ActiveRecord::Migration[8.1]
  def change
    change_table :holding_terms, bulk: true do |t|
      t.date :purchase_date
      t.date :issue_date
      t.decimal :amount_original, precision: 19, scale: 4
      t.decimal :amount_profit, precision: 19, scale: 4
      t.decimal :income_tax_amount, precision: 19, scale: 4
      t.decimal :iof_amount, precision: 19, scale: 4
      t.string :investment_type
      t.string :investment_subtype
    end
  end
end
