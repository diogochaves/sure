# Moves linked vehicles to the month's FIPE table price. FIPE publishes the
# new table in the first days of the month, so this runs on the 6th (see
# config/schedule.yml). A vehicle whose value was corrected by hand since its
# last FIPE update is skipped (Vehicle::FipeValuation#manual_value_newer?).
class SyncVehicleFipeValuationsJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  def perform
    provider = Vehicle::FipeValuation.provider

    Vehicle.where.not(fipe_code: nil).includes(:account).find_each do |vehicle|
      next unless vehicle.account&.active?

      result = Vehicle::FipeValuation.new(vehicle, provider: provider).refresh!
      capture(vehicle, "FIPE refresh failed: #{result.error&.message}") if result.status == :failed
    rescue => e
      capture(vehicle, "Error refreshing FIPE value: #{e.class} - #{e.message}")
    end
  end

  private
    def capture(vehicle, message)
      DebugLogEntry.capture(
        category: "provider_sync_error", level: "error", message: message,
        source: self.class.name, provider_key: "brasil_api_fipe",
        account: vehicle.account, metadata: { vehicle_id: vehicle.id }
      )
    end
end
