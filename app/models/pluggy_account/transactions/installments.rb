# frozen_string_literal: true

# Which day a card's installment is booked on.
#
# Installment n of a purchase belongs to the bill n - 1 months after it. Most
# come dated inside that bill, but older ones can all come dated on the
# purchase, which would pile them into one month. Such an installment is moved
# to its bill's month. Anything else keeps the bank's date, including one
# charged early on purpose, which comes dated inside the bill it was charged on.
class PluggyAccount::Transactions::Installments
  include PluggyAccount::DataHelpers

  # @param rows [Array<Hash>] every row of the card's snapshot
  def initialize(rows)
    @rows = rows
  end

  # @param date [Date] the day the row came dated on
  def booking_date(row, date)
    card = card_data(row)
    number = card[:installmentNumber].to_i
    # A row with a bill date is already dated by its bill.
    return date if number < 2 || card[:billPostDate].present?

    bill = bill_periods[card[:billId]]
    purchase = parse_date(card[:purchaseDate])
    return date if bill.nil? || purchase.nil? || bill.cover?(date)

    purchase.next_month(number - 1)
  end

  private

    attr_reader :rows

    # The days each bill covers, from its rows whose dates can be trusted: the
    # ones that are not a second or later installment.
    def bill_periods
      @bill_periods ||= rows
        .reject { |row| card_data(row)[:billId].blank? || card_data(row)[:installmentNumber].to_i >= 2 }
        .group_by { |row| card_data(row)[:billId] }
        .transform_values { |bill_rows| bill_rows.filter_map { |row| parse_date(row[:date]) }.minmax }
        .reject { |_, days| days.none? }
        .transform_values { |first, last| first..last }
    end

    def card_data(row)
      row[:creditCardMetadata] || {}
    end
end
