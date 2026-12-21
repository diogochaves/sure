# YNAB's "age of money": how many days, on average, the money spent lately
# had been in the accounts before it went. Money that came in on the 5th and
# was spent on the 20th is 15 days old. Living paycheck to paycheck keeps it
# low; a month ahead puts it past 30.
#
# Inflows (income into cash accounts) queue up oldest first, starting with
# what the cash accounts held when the window opens. Each spending, on a cash
# account or a card, takes from the oldest money still in the queue. The age
# is the average over the last `SAMPLE` spendings. Spending with no money left
# in the queue (more spent than came in) is zero days old.
#
# Transfers between accounts, card payments and excluded entries are neither:
# they move money that was already counted.
class Budget::AgeOfMoney
  WINDOW = 365.days
  SAMPLE = 10
  KINDS = %w[standard one_time loan_payment investment_contribution].freeze

  def initialize(budget)
    @budget = budget
  end

  # Whole days, or nil when there is no spending to measure.
  def days
    return @days if defined?(@days)

    ages = spending_ages.last(SAMPLE)
    @days = ages.empty? ? nil : (ages.sum / ages.size).round
  end

  private
    attr_reader :budget

    def start_date
      @start_date ||= Date.current - WINDOW
    end

    def spending_ages
      queue = []
      queue << [ start_date, opening_cash ] if opening_cash.positive?
      inflows = inflow_rows
      ages = []

      spending_rows.each do |date, amount|
        # Money that arrived up to this day is in the queue before it is spent.
        queue << inflows.shift while inflows.any? && inflows.first[0] <= date

        left = amount
        weighted = 0.to_d
        while left.positive? && queue.any?
          taken = [ left, queue.first[1] ].min
          weighted += taken * (date - queue.first[0]).to_i
          queue.first[1] -= taken
          left -= taken
          queue.shift if queue.first[1].zero?
        end
        ages << weighted / amount
      end

      ages
    end

    def opening_cash
      @opening_cash ||= budget.cash_accounts.sum do |account|
        row = account.balances.where("date <= ?", start_date).order(date: :desc).first
        row ? convert(row.balance.to_d, account.currency) : 0.to_d
      end
    end

    def inflow_rows
      rows(budget.cash_accounts, "entries.amount < 0").map { |date, amount, currency| [ date, convert(-amount, currency) ] }
    end

    def spending_rows
      accounts = budget.cash_accounts.or(budget.card_accounts)
      rows(accounts, "entries.amount > 0").map { |date, amount, currency| [ date, convert(amount, currency) ] }
                                         .reject { |_, amount| amount.zero? }
    end

    def rows(accounts, sign)
      Entry.joins("INNER JOIN transactions ON transactions.id = entries.entryable_id AND entries.entryable_type = 'Transaction'")
           .where(account_id: accounts.select(:id), excluded: false, parent_entry_id: nil)
           .where(transactions: { kind: KINDS })
           .where(sign)
           .where(date: start_date..Date.current)
           .order(:date, :id)
           .pluck(:date, :amount, :currency)
    end

    def convert(amount, currency)
      budget.to_budget_currency(amount, currency)
    end
end
