# frozen_string_literal: true

# Reads the values Pluggy sends.
module PluggyAccount::DataHelpers
  DATE_WITHOUT_TIME = /\A\d{4}-\d{2}-\d{2}T00:00:00(\.\d+)?Z\z/

  private

    def parse_decimal(value)
      BigDecimal(value.to_s) if value.present?
    rescue ArgumentError
      nil
    end

    # Pluggy sends money as floats ("55.900000000001"). Duplicate matching
    # compares the amount before it is stored, so it is rounded to its
    # currency's precision first.
    def round_money(amount, currency)
      # Without cents, round answers an Integer.
      amount.round(Money::Currency.new(currency).default_precision).to_d
    rescue Money::Currency::UnknownCurrencyError
      amount
    end

    # Most rows carry the moment it happened, read in the family's time zone.
    # A date with no time comes as midnight in UTC, which in Brazil is still
    # the day before, so that one is taken as written.
    def parse_date(value)
      return if value.blank?
      return Date.iso8601(value[0, 10]) if value.match?(DATE_WITHOUT_TIME)

      Time.zone.parse(value)&.to_date
    rescue ArgumentError
      nil
    end
end
