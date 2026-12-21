# Brazil's FIPE vehicle price table through BrasilAPI (https://brasilapi.com.br),
# an open, keyless proxy for the table FIPE publishes each month.
#
# GET /api/fipe/preco/v1/{fipe_code} answers with one row per model year and
# fuel of that FIPE code, priced from the latest reference table. BrasilAPI
# caches the answer for a day. Only the FIPE code leaves the app.
class Provider::BrasilApiFipe < Provider
  extend SslConfigurable

  Error = Class.new(Provider::Error)

  # FIPE lists a brand-new vehicle under model year 32000.
  ZERO_KM_YEAR = 32_000
  CURRENCY = "BRL".freeze

  Price = Data.define(:fipe_code, :model_year, :fuel, :fuel_code, :value, :reference_month, :brand, :model) do
    def zero_km?
      model_year == ZERO_KM_YEAR
    end
  end

  FIPE_CODE = /\A\d{6}-\d\z/

  def self.valid_code?(code)
    FIPE_CODE.match?(code.to_s.strip)
  end

  # Every model year and fuel priced under `fipe_code`.
  def prices(fipe_code)
    with_provider_response(error_transformer: method(:transform_error)) do
      code = fipe_code.to_s.strip
      raise Error.new(I18n.t("providers.brasil_api_fipe.errors.invalid_code")) unless self.class.valid_code?(code)

      Array(client.get("/api/fipe/preco/v1/#{code}").body).map { |row| parse(row) }
    end
  end

  # The row for one model year and fuel, or nil.
  def price_for(fipe_code, model_year:, fuel_code:)
    response = prices(fipe_code)
    return response unless response.success?

    row = response.data.find { |p| p.model_year == model_year.to_i && p.fuel_code == fuel_code.to_s }
    row ? Response.new(success?: true, data: row, error: nil) : Response.new(success?: false, data: nil, error: Error.new(I18n.t("providers.brasil_api_fipe.errors.year_not_listed")))
  end

  private
    def parse(row)
      row = row.with_indifferent_access
      Price.new(
        fipe_code: row[:codigoFipe].to_s,
        model_year: row[:anoModelo].to_i,
        fuel: row[:combustivel].to_s,
        fuel_code: row[:siglaCombustivel].to_s,
        value: parse_brl(row[:valor]),
        reference_month: row[:mesReferencia].to_s.squish,
        brand: row[:marca].to_s,
        model: row[:modelo].to_s
      )
    end

    # "R$ 104.512,00" → 104512.00
    def parse_brl(text)
      digits = text.to_s.gsub(/[^\d,]/, "").tr(",", ".")
      raise Error.new(I18n.t("providers.brasil_api_fipe.errors.unavailable")) if digits.blank?

      BigDecimal(digits)
    end

    def transform_error(error)
      case error
      when Error then error
      when Faraday::BadRequestError then Error.new(I18n.t("providers.brasil_api_fipe.errors.invalid_code"))
      else Error.new(I18n.t("providers.brasil_api_fipe.errors.unavailable"))
      end
    end

    def base_url
      ENV["BRASIL_API_URL"] || "https://brasilapi.com.br"
    end

    def client
      @client ||= Faraday.new(url: base_url, ssl: self.class.faraday_ssl_options) do |faraday|
        faraday.request(:retry, { max: 2, interval: 1.0, backoff_factor: 2 })
        faraday.options.timeout = 20
        faraday.response :raise_error
        faraday.response :json
      end
    end
end
