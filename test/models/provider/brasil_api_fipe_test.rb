require "test_helper"

class Provider::BrasilApiFipeTest < ActiveSupport::TestCase
  include FipeTestHelper

  setup { @provider = Provider::BrasilApiFipe.new }

  test "prices parses every model year and fuel" do
    stub_fipe

    response = @provider.prices(FIPE_CODE)

    assert response.success?
    first, zero_km = response.data
    assert_equal [ 2023, "G", "Gasolina", BigDecimal("104512.00"), "dezembro de 2026" ],
                 [ first.model_year, first.fuel_code, first.fuel, first.value, first.reference_month ]
    assert zero_km.zero_km?
  end

  test "price_for picks the model year and fuel" do
    stub_fipe

    assert_equal BigDecimal("130000"), @provider.price_for(FIPE_CODE, model_year: 32000, fuel_code: "G").data.value
    assert_not @provider.price_for(FIPE_CODE, model_year: 2019, fuel_code: "G").success?
  end

  test "a malformed code is refused without a request" do
    response = @provider.prices("abc")

    assert_not response.success?
    assert_equal I18n.t("providers.brasil_api_fipe.errors.invalid_code"), response.error.message
  end

  test "an upstream failure reads as unavailable" do
    stub_fipe({ "message" => "boom" }, status: 500)

    response = @provider.prices(FIPE_CODE)

    assert_not response.success?
    assert_equal I18n.t("providers.brasil_api_fipe.errors.unavailable"), response.error.message
  end
end
