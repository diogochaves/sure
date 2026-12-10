class Assistant::Function::GetUpcomingInstallments < Assistant::Function
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "get_upcoming_installments"
    end

    def description
      <<~INSTRUCTIONS
        Lists card installments still to come after this month's bill, one
        entry per purchase: installments left, their amount, the total left,
        the last due month, and `breakeven_discount_percent`, the discount
        above which paying the purchase off early beats leaving the money
        where it yields `monthly_yield_percent` (yield × average months
        brought forward; income tax on the yield makes the real bar slightly
        lower). Also the total due per month.

        Parameters:
        - `monthly_yield_percent` (optional): gross monthly yield of the money if not used, 0..10. Default 1.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(properties: {
      monthly_yield_percent: { type: "number", minimum: 0, maximum: 10, description: "Gross monthly yield on idle cash, in percent." }
    })
  end

  def call(params = {})
    yield_percent = params["monthly_yield_percent"].presence&.to_d || UpcomingInstallments::DEFAULT_MONTHLY_YIELD * 100
    return error("invalid_params", "monthly_yield_percent must be between 0 and 10.") unless yield_percent.between?(0, 10)

    currency = family.primary_currency_code
    inst = UpcomingInstallments.new(accounts: user.accessible_accounts, currency: currency, monthly_yield: yield_percent / 100)

    {
      currency: currency,
      monthly_yield_percent: yield_percent.to_f,
      total: amount(inst.total, currency),
      by_month: inst.by_month.map { |month, total| { month: month.strftime("%Y-%m"), amount: amount(total, currency) } },
      purchases: inst.purchases.map do |p|
        {
          name: p.name,
          account: p.account.name,
          category: p.category&.name,
          installment_amount: amount(p.installment_amount, currency),
          remaining_count: p.remaining_count,
          total_count: p.total_count,
          remaining_amount: amount(p.remaining_amount, currency),
          last_due_month: p.last_due_on.strftime("%Y-%m"),
          average_months_ahead: p.average_months_ahead.to_f,
          breakeven_discount_percent: (p.breakeven_discount * 100).round(2).to_f
        }
      end
    }
  end
end
