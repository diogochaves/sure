# What part of a goal's backing could be redeemed today and what only from a
# later date (Goal::Liquidity), with the rule behind the split.
class Goals::LiquidityBreakdownComponent < ApplicationComponent
  def initialize(goal:)
    @goal = goal
  end

  attr_reader :goal

  delegate :liquidity, to: :goal

  # A closed goal reports a frozen figure, so today's liquidity says nothing
  # about it.
  def render?
    goal.completed_amount.blank? && liquidity.any?
  end

  def tranche_label(tranche)
    if tranche.available_on
      t("goals.liquidity_breakdown.available_from", date: helpers.l(tranche.available_on))
    else
      t("goals.liquidity_breakdown.at_maturity")
    end
  end

  def partial_account_names
    liquidity.partially_backed_accounts.map(&:name).to_sentence
  end
end
