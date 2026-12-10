require "test_helper"

class Vehicle::FipeValuationTest < ActiveSupport::TestCase
  include FipeTestHelper

  setup do
    @account = brl_vehicle_account
    @vehicle = @account.vehicle
  end

  test "link stores the entry and sets the balance to the table price" do
    stub_fipe

    result = Vehicle::FipeValuation.new(@vehicle).link!(fipe_code: FIPE_CODE, model_year: 2023, fuel_code: "G")

    assert result.success?, result.inspect
    @vehicle.reload
    assert_equal [ FIPE_CODE, 2023, "G", "dezembro de 2026", Date.current ],
                 [ @vehicle.fipe_code, @vehicle.fipe_model_year, @vehicle.fipe_fuel_code, @vehicle.fipe_reference_month, @vehicle.fipe_last_synced_on ]
    assert_equal 104_512, @account.reload.balance
    assert_equal I18n.t("vehicles.fipe.entry_name"), @account.entries.valuations.find_by(date: Date.current).name
  end

  test "an account in another currency cannot be linked" do
    @account.update_columns(currency: "USD")

    assert_equal :wrong_currency, Vehicle::FipeValuation.new(@vehicle.reload).link!(fipe_code: FIPE_CODE, model_year: 2023, fuel_code: "G").status
  end

  test "refresh moves to the new month's price" do
    stub_fipe
    Vehicle::FipeValuation.new(@vehicle).link!(fipe_code: FIPE_CODE, model_year: 2023, fuel_code: "G")
    stub_fipe(fipe_rows(value: "R$ 101.000,00", month: "janeiro de 2027"))

    travel_to(Date.current + 35.days) do
      assert Vehicle::FipeValuation.new(@vehicle.reload).refresh!.success?
    end

    assert_equal 101_000, @account.reload.balance
    assert_equal "janeiro de 2027", @vehicle.reload.fipe_reference_month
  end

  test "a value typed in after the last FIPE update is kept unless forced" do
    stub_fipe
    Vehicle::FipeValuation.new(@vehicle).link!(fipe_code: FIPE_CODE, model_year: 2023, fuel_code: "G")

    travel_to(Date.current + 3.days) do
      @account.reload.set_current_balance(95_000)
      valuation = Vehicle::FipeValuation.new(@vehicle.reload)

      assert valuation.manual_value_newer?
      assert_equal :manual_value_newer, valuation.refresh!.status
      assert_equal 95_000, @account.reload.balance

      assert valuation.refresh!(force: true).success?
      assert_equal 104_512, @account.reload.balance
    end
  end

  test "unlink keeps the recorded values" do
    stub_fipe
    valuation = Vehicle::FipeValuation.new(@vehicle)
    valuation.link!(fipe_code: FIPE_CODE, model_year: 2023, fuel_code: "G")

    valuation.unlink!

    assert_nil @vehicle.reload.fipe_code
    assert_equal 104_512, @account.reload.balance
    assert_equal :not_linked, valuation.refresh!.status
  end
end
