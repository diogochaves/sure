# Keeps a vehicle's value on its FIPE table price (Provider::BrasilApiFipe).
#
# Linking stores the FIPE code, model year and fuel and records the first
# value. A refresh writes the latest table price as the account's current
# balance, named so the activity feed says where it came from. The monthly
# job leaves alone a vehicle whose latest value was entered by hand after
# the last FIPE update, so a correction is not silently overwritten; a
# user-requested refresh (force) replaces it.
class Vehicle::FipeValuation
  Result = Data.define(:status, :price, :error) do
    def success? = status == :updated
  end

  def self.provider
    Provider::BrasilApiFipe.new
  end

  attr_reader :vehicle

  def initialize(vehicle, provider: self.class.provider)
    @vehicle = vehicle
    @provider = provider
  end

  def account = vehicle.account

  def linkable?
    account.currency == Provider::BrasilApiFipe::CURRENCY
  end

  def link!(fipe_code:, model_year:, fuel_code:)
    return Result.new(:wrong_currency, nil, nil) unless linkable?

    response = @provider.price_for(fipe_code, model_year: model_year, fuel_code: fuel_code)
    return Result.new(:failed, nil, response.error) unless response.success?

    write!(response.data, link: true)
  end

  def refresh!(force: false)
    return Result.new(:not_linked, nil, nil) if vehicle.fipe_code.blank?
    return Result.new(:wrong_currency, nil, nil) unless linkable?
    return Result.new(:manual_value_newer, nil, nil) if !force && manual_value_newer?

    response = @provider.price_for(vehicle.fipe_code, model_year: vehicle.fipe_model_year, fuel_code: vehicle.fipe_fuel_code)
    return Result.new(:failed, nil, response.error) unless response.success?

    write!(response.data)
  end

  def unlink!
    vehicle.update!(fipe_code: nil, fipe_model_year: nil, fipe_fuel_code: nil, fipe_description: nil,
                    fipe_reference_month: nil, fipe_last_synced_on: nil)
  end

  # The latest value was typed in after the last FIPE update.
  def manual_value_newer?
    return false if vehicle.fipe_last_synced_on.nil?

    latest = account.entries.valuations.order(date: :desc, updated_at: :desc).first
    return false if latest.nil?

    latest.date > vehicle.fipe_last_synced_on ||
      (latest.date == vehicle.fipe_last_synced_on && latest.name != entry_name)
  end

  def entry_name
    I18n.t("vehicles.fipe.entry_name")
  end

  private
    def write!(price, link: false)
      result = nil
      Vehicle.transaction do
        result = account.set_current_balance(price.value)
        raise ActiveRecord::Rollback unless result.success?

        account.entries.valuations.find_by(date: Date.current)&.update!(name: entry_name)

        attributes = { fipe_reference_month: price.reference_month, fipe_last_synced_on: Date.current,
                       fipe_description: [ price.brand, price.model ].compact_blank.join(" ") }
        attributes.merge!(fipe_code: price.fipe_code, fipe_model_year: price.model_year, fipe_fuel_code: price.fuel_code) if link
        vehicle.update!(attributes)
      end

      return Result.new(:updated, price, nil) if result&.success?

      Result.new(:failed, price, Provider::BrasilApiFipe::Error.new(result&.error.to_s))
    end
end
