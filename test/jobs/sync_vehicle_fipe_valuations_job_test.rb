require "test_helper"

class SyncVehicleFipeValuationsJobTest < ActiveJob::TestCase
  include FipeTestHelper

  test "refreshes linked vehicles and leaves others alone" do
    linked = brl_vehicle_account
    linked.vehicle.update!(fipe_code: FIPE_CODE, fipe_model_year: 2023, fipe_fuel_code: "G")
    unlinked = brl_vehicle_account(balance: 50_000)
    stub_fipe

    SyncVehicleFipeValuationsJob.perform_now

    assert_equal 104_512, linked.reload.balance
    assert_equal 50_000, unlinked.reload.balance
  end

  test "a failure is logged and does not stop the run" do
    linked = brl_vehicle_account
    linked.vehicle.update!(fipe_code: FIPE_CODE, fipe_model_year: 2023, fipe_fuel_code: "G")
    stub_fipe({ "message" => "boom" }, status: 500)

    assert_difference -> { DebugLogEntry.where(source: "SyncVehicleFipeValuationsJob").count }, 1 do
      SyncVehicleFipeValuationsJob.perform_now
    end
  end
end
