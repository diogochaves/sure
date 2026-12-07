# frozen_string_literal: true

# The bank behind a Meu Pluggy connection. Pluggy's API names Meu Pluggy as
# such a connection's institution, but its bank accounts carry the bank's
# COMPE code, from the Banco Central's list of payment system participants,
# at the start of bankData.transferNumber ("341/0001/12345-6"). Credit cards
# and investments carry no code, so a connection without a bank account, or
# with a code not listed here, names no bank.
class PluggyItem::Bank
  BANKS = {
    "001" => [ "Banco do Brasil", "bb.com.br" ],
    "033" => [ "Santander", "santander.com.br" ],
    "041" => [ "Banrisul", "banrisul.com.br" ],
    "070" => [ "BRB", "brb.com.br" ],
    "077" => [ "Inter", "inter.co" ],
    "102" => [ "XP", "xpi.com.br" ],
    "104" => [ "Caixa", "caixa.gov.br" ],
    "121" => [ "Agibank", "agibank.com.br" ],
    "197" => [ "Stone", "stone.com.br" ],
    "208" => [ "BTG Pactual", "btgpactual.com" ],
    "212" => [ "Banco Original", "original.com.br" ],
    "237" => [ "Bradesco", "bradesco.com.br" ],
    "260" => [ "Nubank", "nubank.com.br" ],
    "290" => [ "PagBank", "pagbank.com.br" ],
    "323" => [ "Mercado Pago", "mercadopago.com.br" ],
    "336" => [ "C6 Bank", "c6bank.com.br" ],
    "341" => [ "Itaú", "itau.com.br" ],
    "380" => [ "PicPay", "picpay.com" ],
    "403" => [ "Cora", "cora.com.br" ],
    "422" => [ "Safra", "safra.com.br" ],
    "536" => [ "Neon", "neon.com.br" ],
    "623" => [ "Banco Pan", "bancopan.com.br" ],
    "748" => [ "Sicredi", "sicredi.com.br" ],
    "756" => [ "Sicoob", "sicoob.com.br" ]
  }.freeze

  TRANSFER_NUMBER_CODE = %r{\A\s*(\d{1,3})\s*/}

  # Institution attributes for the first listed bank among the accounts'
  # transfer numbers, or nil.
  def self.institution_attributes_for(accounts_data)
    name, domain = Array(accounts_data).lazy.filter_map { |account| BANKS[code_for(account)] }.first
    return unless name

    { institution_name: name, institution_url: "https://#{domain}", institution_domain: domain, institution_color: nil }
  end

  def self.code_for(account)
    transfer_number = account.is_a?(Hash) ? account.dig("bankData", "transferNumber") : nil
    match = TRANSFER_NUMBER_CODE.match(transfer_number.to_s)
    match && match[1].rjust(3, "0")
  end
end
