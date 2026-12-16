# frozen_string_literal: true

# Fills a linked loan's terms from what Pluggy reports for it (GET /loans,
# kept in the account's raw_payload by PluggyItem::Importer#import_loans!):
# the contracted amount, the contract date, the term, the rate type and, for
# a pre-fixed rate, the annual rate. Only details the loan does not have yet
# are written, and never one the user locked.
class PluggyAccount::LoanDetailsProcessor
  include PluggyAccount::DataHelpers

  MONTHS_PER_TERM_UNIT = { "MONTH" => 1, "MES" => 1, "YEAR" => 12, "ANO" => 12 }.freeze
  MONTHLY = %w[MONTHLY MENSAL MES AM].freeze
  YEARLY = %w[YEARLY ANUAL ANO AA].freeze
  SIMPLE = %w[SIMPLE SIMPLES].freeze

  def initialize(pluggy_account)
    @pluggy_account = pluggy_account
  end

  def process
    return unless account&.accountable_type == "Loan" && loan_data.present?

    attributes = {
      initial_balance: parse_decimal(loan_data["contractAmount"]),
      start_date: start_date,
      term_months: term_months,
      rate_type: rate_type,
      interest_rate: interest_rate,
      subtype: subtype
    }.compact.select { |attribute, _| loan.public_send(attribute).blank? && !loan.locked?(attribute) }

    Account::ProviderImportAdapter.new(account).update_accountable_attributes(attributes: attributes, source: "pluggy")
  end

  private
    attr_reader :pluggy_account

    def account
      pluggy_account.current_account
    end

    def loan
      account.accountable
    end

    def loan_data
      @loan_data ||= (pluggy_account.raw_payload.presence || {}).to_h.deep_stringify_keys["loan"]
    end

    # Sure takes no loan starting after today.
    def start_date
      date = parse_date(loan_data["contractDate"])
      date if date && date <= Date.current
    end

    def term_months
      installments = loan_data["installments"] || {}
      months = MONTHS_PER_TERM_UNIT[installments["typeNumberOfInstallments"].to_s.upcase]
      total = installments["totalNumberOfInstallments"].to_i
      months * total if months && total.positive?
    end

    def rate
      @rate ||= Array(loan_data["interestRates"]).first || {}
    end

    def pre_fixed?
      rate["referentialRateIndexerType"].to_s.upcase == "PRE_FIXADO" && parse_decimal(rate["postFixedRate"]).to_d.zero?
    end

    def rate_type
      return if rate.blank?

      pre_fixed? ? Loan::FIXED_RATE_TYPE : "variable"
    end

    # Pluggy reports a rate as a fraction over its period; Sure keeps the
    # annual percentage. A monthly rate is compounded unless the contract says
    # it is simple. A rate outside what Sure takes is left out.
    def interest_rate
      return unless pre_fixed?

      fraction = parse_decimal(rate["preFixedRate"])
      return if fraction.nil?

      periodicity = rate["taxPeriodicity"].to_s.upcase
      annual =
        if YEARLY.include?(periodicity)
          fraction
        elsif MONTHLY.include?(periodicity)
          SIMPLE.include?(rate["interestRateType"].to_s.upcase) ? fraction * 12 : (1 + fraction)**12 - 1
        end
      return if annual.nil?

      percentage = (annual * 100).round(3)
      percentage if percentage.between?(0, Loan::MAX_INTEREST_RATE)
    end

    def subtype
      type = loan_data["type"].to_s.upcase
      if type.match?(/IMOBILIARIO|HABITACIONAL/) then "mortgage"
      elsif type.include?("VEICULO") then "auto"
      else "other"
      end
    end
end
