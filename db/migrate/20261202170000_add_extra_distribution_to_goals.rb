# How money that comes in beyond the month's planned income is shared out:
# goals with a refill position are topped up to their target first, in that
# order; what is left is split by each goal's share percent.
class AddExtraDistributionToGoals < ActiveRecord::Migration[8.1]
  def change
    add_column :goals, :extra_refill_position, :integer
    add_column :goals, :extra_share_percent, :decimal, precision: 5, scale: 2
    add_check_constraint :goals, "extra_share_percent IS NULL OR (extra_share_percent > 0 AND extra_share_percent <= 100)",
                         name: "chk_goals_extra_share_percent_range"
  end
end
