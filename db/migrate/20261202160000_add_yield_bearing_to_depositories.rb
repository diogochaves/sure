# Whether a cash account pays interest on its balance (many Brazilian checking
# accounts pay a share of the CDI), so the budget stops calling goal money held
# there idle.
class AddYieldBearingToDepositories < ActiveRecord::Migration[8.1]
  def change
    add_column :depositories, :yield_bearing, :boolean, default: false, null: false
  end
end
