# How much of a goal's backing could be redeemed today without losing money,
# and how much only from a later date, from the redemption terms of the
# linked investment accounts' holdings (HoldingTerm).
#
# The figure is approximate. An earmark names an amount of an account, not
# which of its holdings it is, so a goal that backs only part of an account
# is counted against the account's most liquid money first: its cash, then
# holdings redeemable today, then locked holdings by the date they unlock.
# Cash accounts, investment cash and holdings with no terms count as
# available today; a holding locked until a maturity it does not report
# counts as available on an unknown date.
class Goal::Liquidity
  Tranche = Data.define(:available_on, :money)

  def initialize(goal, today: Date.current)
    @goal = goal
    @today = today
  end

  # Whether any linked account has holdings with terms. Without one the whole
  # backing is available today and there is nothing to tell.
  def any?
    accounts_with_terms.any?
  end

  def available_today_money
    Money.new(native_tranches.select { |t| t.available_on == @today }.sum { |t| converted(t) }, @goal.currency)
  end

  # Backing available only later, one tranche per date in goal currency,
  # earliest first; a tranche with no known date comes last.
  def later_tranches
    @later_tranches ||= native_tranches
      .reject { |t| t.available_on == @today }
      .group_by(&:available_on)
      .map { |date, tranches| Tranche.new(available_on: date, money: Money.new(tranches.sum { |t| converted(t) }, @goal.currency)) }
      .sort_by { |t| undated_last(t.available_on) }
  end

  # The investment accounts with locked holdings that the goal backs only
  # part of, where the most-liquid-first rule decides the answer.
  def partially_backed_accounts
    allocations.select { |a| a[:partial] }.map { |a| a[:account] }
  end

  private
    def accounts_with_terms
      @accounts_with_terms ||= investment_accounts.select { |account| holdings_for(account).any?(&:holding_term) }
    end

    def investment_accounts
      @goal.linked_accounts.select { |account| account.accountable_type == "Investment" }
    end

    def native_tranches
      @native_tranches ||= allocations.flat_map { |a| a[:tranches] }
    end

    def converted(tranche)
      @goal.convert_money(tranche.money).amount
    end

    def allocations
      @allocations ||= @goal.linked_accounts.map { |account| allocate(account) }
    end

    # The account's backing, in its own currency, laid over its buckets from
    # the most liquid. Whatever the buckets do not cover (a balance that
    # differs from cash plus holdings) counts as available today.
    def allocate(account)
      remaining = @goal.account_native_backing(account).amount.to_d
      buckets = buckets_for(account)
      total = buckets.sum { |_, amount| amount }
      tranches = []

      buckets.each do |date, amount|
        break unless remaining.positive?

        taken = [ amount, remaining ].min
        tranches << Tranche.new(available_on: date, money: Money.new(taken, account.currency))
        remaining -= taken
      end
      tranches << Tranche.new(available_on: @today, money: Money.new(remaining, account.currency)) if remaining.positive?

      locked = buckets.any? { |date, amount| date != @today && amount.positive? }
      { account: account, tranches: tranches, partial: locked && @goal.account_native_backing(account).amount.to_d < total }
    end

    # [date, amount] pairs, most liquid first, in the account's currency.
    def buckets_for(account)
      return [ [ @today, account.balance.to_d.clamp(0..) ] ] unless account.accountable_type == "Investment"

      cash = [ [ @today, account.cash_balance.to_d.clamp(0..) ] ]
      holdings = holdings_for(account).map do |holding|
        date = holding.holding_term ? holding.holding_term.redeemable_on(@today) : @today
        [ date, holding.amount_in_account_currency(unconvertible: 0).to_d.clamp(0..) ]
      end

      cash + holdings.sort_by { |date, _| undated_last(date) }
    end

    def undated_last(date)
      date ? [ 0, date ] : [ 1, @today ]
    end

    def holdings_for(account)
      @holdings ||= {}
      @holdings[account.id] ||= account.current_holdings.includes(:holding_term).to_a
    end
end
