# Links a vehicle to its entry in Brazil's FIPE price table (by FIPE code,
# model year and fuel), so its value can follow the table month by month.
class AddFipeToVehicles < ActiveRecord::Migration[8.1]
  def change
    add_column :vehicles, :fipe_code, :string
    add_column :vehicles, :fipe_model_year, :integer
    add_column :vehicles, :fipe_fuel_code, :string
    add_column :vehicles, :fipe_description, :string
    add_column :vehicles, :fipe_reference_month, :string
    add_column :vehicles, :fipe_last_synced_on, :date
  end
end
