# Brazilian taxes on the profit of a fixed-income position redeemed on a given
# day: the regressive income tax and the regressive IOF, both counted in
# calendar days from the purchase date.
#
# A tax-exempt position (LCI, LCA and the like) or one with no known start
# date has no rates.
class FixedIncomeTax
  # Income tax on fixed-income profit by days held: up to 180, 181 to 360,
  # 361 to 720, more than 720. Lei 11.033/2004, art. 1º.
  INCOME_TAX_BRACKETS = [
    { up_to_day: 180, rate: 22.5 },
    { up_to_day: 360, rate: 20.0 },
    { up_to_day: 720, rate: 17.5 },
    { up_to_day: nil, rate: 15.0 }
  ].freeze

  # IOF as a percentage of the profit, for a redemption on day 1 to day 29 of
  # the investment; nothing from day 30 on. Decreto 6.306/2007, art. 32, § 1º,
  # and its Anexo ("Tabela de alíquotas regressivas do IOF").
  IOF_RATES = [
    96, 93, 90, 86, 83, 80, 76, 73, 70, 66,
    63, 60, 56, 53, 50, 46, 43, 40, 36, 33,
    30, 26, 23, 20, 16, 13, 10, 6, 3
  ].freeze

  IOF_FREE_FROM_DAY = IOF_RATES.size + 1

  Change = Data.define(:rate, :on)

  attr_reader :start_date, :today

  def initialize(start_date:, tax_exempt: false, today: Date.current)
    @start_date = start_date
    @tax_exempt = tax_exempt
    @today = today
  end

  def exempt?
    @tax_exempt == true
  end

  def applies?
    !exempt? && start_date.present?
  end

  # Calendar days from the start date to today. A start date ahead of today
  # (a bad report) counts as day 0.
  def days_held
    [ (today - start_date).to_i, 0 ].max if start_date
  end

  def income_tax_rate
    current_bracket&.fetch(:rate)
  end

  # The next, lower income-tax rate and the first day it applies, or nil once
  # the position is in the last bracket.
  def next_income_tax_change
    return nil unless applies?

    bracket = current_bracket
    return nil if bracket[:up_to_day].nil?

    following = INCOME_TAX_BRACKETS[INCOME_TAX_BRACKETS.index(bracket) + 1]
    Change.new(rate: following[:rate], on: start_date + (bracket[:up_to_day] + 1))
  end

  # A same-day redemption (day 0) falls in the table's first line.
  def iof_rate
    return nil unless applies?

    day = [ days_held, 1 ].max
    day < IOF_FREE_FROM_DAY ? IOF_RATES[day - 1] : 0
  end

  # The day IOF stops applying, while it still does.
  def iof_free_on
    start_date + IOF_FREE_FROM_DAY if iof_rate&.positive?
  end

  private
    def current_bracket
      return nil unless applies?

      INCOME_TAX_BRACKETS.find { |bracket| bracket[:up_to_day].nil? || days_held <= bracket[:up_to_day] }
    end
end
