# Card installments still to come, grouped by purchase, so the user can weigh
# paying them early (card issuers often discount anticipated installments)
# against keeping the money where it earns a yield.
#
# Providers that import future installments (Pluggy does) date each one in the
# month its bill falls due and name it with an "N/M" suffix. An installment is
# one of those on a credit card, dated after the current month. Installments of
# one purchase share the account, the name without the suffix, the amount and
# the installment count.
#
# Paying an installment due k months from now today forgoes about k months of
# yield, so anticipating a purchase pays off when its discount beats roughly
# `monthly_yield` × the average months its installments are brought forward.
# That is a gross figure: income tax on the yield makes the real bar a little
# lower.
class UpcomingInstallments
  SUFFIX = /\s*(\d+)\s*\/\s*(\d+)\s*\z/
  DEFAULT_MONTHLY_YIELD = 0.01.to_d

  Purchase = Data.define(:name, :account, :category, :installment_amount, :remaining_count, :total_count,
                         :remaining_amount, :last_due_on, :average_months_ahead, :breakeven_discount)

  attr_reader :currency, :as_of, :monthly_yield

  def initialize(accounts:, currency:, as_of: Date.current, monthly_yield: DEFAULT_MONTHLY_YIELD)
    @accounts = accounts
    @currency = currency
    @as_of = as_of
    @monthly_yield = monthly_yield.to_d
  end

  def any?
    installments.any?
  end

  def total
    installments.sum(&:amount)
  end

  # [[first day of month, total due that month], ...], soonest first.
  def by_month
    installments.group_by { |e| e.date.beginning_of_month }.sort.map { |month, entries| [ month, entries.sum(&:amount) ] }
  end

  # Largest remaining amount first.
  def purchases
    @purchases ||= installments
      .group_by { |e| [ e.account_id, base_name(e.name), e.amount.round(2), suffix(e.name)&.last ] }
      .map { |(_, name, amount, total_count), entries| purchase(name, amount, total_count, entries) }
      .sort_by { |p| [ -p.remaining_amount, p.name ] }
  end

  private
    def installments
      @installments ||= Entry
        .where(account_id: @accounts.where(accountable_type: "CreditCard", currency: currency).select(:id))
        .where(entryable_type: "Transaction", excluded: false)
        .where("entries.amount > 0 AND entries.date > ?", as_of.end_of_month)
        .where("entries.name ~ ?", '\d+\s*/\s*\d+\s*$')
        .preload(:account, entryable: :category)
        .to_a
        .select { |e| suffix(e.name) && !e.split_parent? }
    end

    def purchase(name, amount, total_count, entries)
      months = entries.map { |e| months_ahead(e.date) }
      average = months.sum.fdiv(months.size).to_d
      Purchase.new(
        name: name,
        account: entries.first.account,
        category: entries.first.entryable.category,
        installment_amount: amount,
        remaining_count: entries.size,
        total_count: total_count,
        remaining_amount: entries.sum(&:amount),
        last_due_on: entries.map(&:date).max,
        average_months_ahead: average.round(1),
        breakeven_discount: (average * monthly_yield).round(4)
      )
    end

    def months_ahead(date)
      (date.year * 12 + date.month) - (as_of.year * 12 + as_of.month)
    end

    def suffix(name)
      m = SUFFIX.match(name.to_s)
      m && [ m[1].to_i, m[2].to_i ]
    end

    def base_name(name)
      name.to_s.sub(SUFFIX, "")
    end
end
