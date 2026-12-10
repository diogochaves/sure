module FipeTestHelper
  FIPE_CODE = "001234-5".freeze

  def fipe_rows(value: "R$ 104.512,00", month: "dezembro de 2026 ")
    [
      { "valor" => value, "marca" => "Fiat", "modelo" => "Pulse 1.3 Turbo", "anoModelo" => 2023, "combustivel" => "Gasolina",
        "codigoFipe" => FIPE_CODE, "mesReferencia" => month, "tipoVeiculo" => 1, "siglaCombustivel" => "G", "dataConsulta" => "segunda-feira, 2 de dezembro de 2026 10:00" },
      { "valor" => "R$ 130.000,00", "marca" => "Fiat", "modelo" => "Pulse 1.3 Turbo", "anoModelo" => 32000, "combustivel" => "Gasolina",
        "codigoFipe" => FIPE_CODE, "mesReferencia" => month, "tipoVeiculo" => 1, "siglaCombustivel" => "G", "dataConsulta" => "segunda-feira, 2 de dezembro de 2026 10:00" }
    ]
  end

  def stub_fipe(rows = fipe_rows, status: 200)
    stub_request(:get, "https://brasilapi.com.br/api/fipe/preco/v1/#{FIPE_CODE}")
      .to_return(status: status, body: rows.to_json, headers: { "Content-Type" => "application/json" })
  end

  def brl_vehicle_account(family: families(:dylan_family), balance: 90_000)
    Account.create!(family: family, owner: users(:family_admin), name: "Carro", balance: balance, currency: "BRL",
                    accountable: Vehicle.new(make: "Fiat", model: "Pulse", year: 2023), status: "active")
  end
end
