# frozen_string_literal: true

require "test_helper"

# A card whose bills run from the 3rd to the 2nd: "nov" from November 4 to
# December 2, "dec" from December 3 to January 2, and so on.
class PluggyAccount::Transactions::InstallmentsTest < ActiveSupport::TestCase
  BILLS = {
    "nov" => %w[2024-11-04 2024-12-02], "dec" => %w[2024-12-03 2025-01-02],
    "jan" => %w[2025-01-03 2025-02-02], "feb" => %w[2025-02-03 2025-03-02]
  }.freeze

  test "installments that all come dated on the purchase move to their bills' months" do
    assert_equal %w[2024-12-27 2025-01-27 2025-02-27].map(&:to_date),
                 [ [ 2, "dec" ], [ 3, "jan" ], [ 4, "feb" ] ].map { |number, bill| booking_date("2024-11-29", number: number, bill: bill) }
  end

  test "an installment dated inside its own bill keeps its date" do
    assert_equal "2024-11-28".to_date, booking_date("2024-11-28", number: 5, bill: "nov"), "charged early"
    assert_equal "2024-12-03".to_date, booking_date("2024-12-03", number: 2, bill: "dec")
  end

  test "the first installment, and one dated by its bill, keep their date" do
    assert_equal "2024-11-29".to_date, booking_date("2024-11-29", number: 1, bill: "feb")
    assert_equal "2024-11-29".to_date, booking_date("2024-11-29", number: 4, bill: "feb", billPostDate: "2024-11-29")
  end

  test "an installment whose bill or purchase is unknown keeps its date" do
    assert_equal "2024-11-29".to_date, booking_date("2024-11-29", number: 3, bill: nil)
    assert_equal "2024-11-29".to_date, booking_date("2024-11-29", number: 3, bill: "only-installments")
    assert_equal "2024-11-29".to_date, booking_date("2024-11-29", number: 3, bill: "jan", purchaseDate: nil)
  end

  private

    def booking_date(date, number:, bill:, **card)
      installment = row(date, billId: bill, installmentNumber: number, purchaseDate: "2024-11-27T21:11:00.000Z", **card)
      purchases = BILLS.flat_map { |id, days| days.map { |day| row(day, billId: id) } }

      PluggyAccount::Transactions::Installments.new(purchases + [ installment ]).booking_date(installment, date.to_date)
    end

    def row(date, **card)
      { date: "#{date}T15:00:00.000Z", creditCardMetadata: card }.with_indifferent_access
    end
end
