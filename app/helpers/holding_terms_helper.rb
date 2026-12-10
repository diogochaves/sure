module HoldingTermsHelper
  # rateType values that name a prefixed rate rather than an index.
  PREFIXED_RATE_INDEXES = %w[PRE PREFIXADO PREFIXED FIXED].freeze

  # "Redeemable today", "Locked until 05/03/2027" or "Locked until maturity",
  # as a status pill.
  def holding_liquidity_pill(term)
    render DS::Pill.new(
      label: holding_liquidity_label(term),
      tone: term.redeemable_today? ? :success : :warning,
      marker: false
    )
  end

  def holding_liquidity_label(term)
    date = term.redeemable_on

    if date.nil?
      t("holding_terms.liquidity.locked_until_maturity")
    elsif date == Date.current
      t("holding_terms.liquidity.redeemable_today")
    else
      t("holding_terms.liquidity.locked_until", date: l(date))
    end
  end

  # What tells one fixed-income position from another when the provider names
  # them all after the issuer: "102% of CDI · matures 08/2028". Nil when the
  # term says neither.
  def holding_term_subtitle(term)
    parts = [ holding_rate_label(term) ]
    parts << t("holding_terms.matures", date: l(term.maturity_date, format: "%m/%Y")) if term.maturity_date
    parts.compact.join(" · ").presence
  end

  # The position's remuneration, e.g. "110% of CDI", "IPCA + 5.5% p.a." or
  # "12% p.a.", or nil when the provider reports none.
  def holding_rate_label(term)
    index = term.rate_index.presence
    index = nil if index && PREFIXED_RATE_INDEXES.include?(index)
    percent = term.rate_index_percent
    fixed = term.fixed_annual_rate

    parts = []
    if index && percent
      parts << t("holding_terms.rate.percent_of_index", percent: holding_rate_percentage(percent), index: index)
    elsif index
      parts << index
    end
    # Pluggy reports a zero spread on plain CDI positions; "110% of CDI + 0% p.a." says nothing more.
    parts << t("holding_terms.rate.annual", rate: holding_rate_percentage(fixed)) if fixed && (fixed.to_d.nonzero? || parts.empty?)

    parts.join(" + ").presence
  end

  def holding_liquidity_override_options
    [
      [ t("holding_terms.override.derived"), "" ],
      [ t("holding_terms.override.daily"), "daily" ],
      [ t("holding_terms.override.at_maturity"), "at_maturity" ]
    ]
  end

  # "R$ 12.30 (23% of the profit)", or the amount alone when the profit is
  # unknown; nil without a net redemption figure.
  def holding_redemption_cost_label(holding, term)
    gross = holding.amount_money
    cost = term.redemption_cost_money(gross)
    return nil unless cost

    percent = term.redemption_cost_percent_of_profit(gross)
    return format_money(cost) unless percent

    t("holding_terms.redemption.cost_with_share", amount: format_money(cost), percent: holding_tax_percentage(percent))
  end

  # "Exempt", "22.5%" or "No purchase date", or nil for a position the
  # fixed-income tables do not cover.
  def holding_income_tax_label(term)
    tax = term.fixed_income_tax
    return nil unless tax
    return t("holding_terms.redemption.exempt") if tax.exempt?
    return t("holding_terms.redemption.no_start_date") unless tax.applies?

    holding_tax_percentage(tax.income_tax_rate)
  end

  # "Drops to 20% on 10/07/2027" while a lower bracket lies ahead.
  def holding_income_tax_change_label(term)
    change = term.fixed_income_tax&.next_income_tax_change
    t("holding_terms.redemption.drops_to", rate: holding_tax_percentage(change.rate), date: l(change.on)) if change
  end

  # "IOF 66% until 09/02/2027" in the first 29 days.
  def holding_iof_label(term)
    tax = term.fixed_income_tax
    return nil unless tax&.iof_free_on

    t("holding_terms.redemption.iof_until", rate: holding_tax_percentage(tax.iof_rate), date: l(tax.iof_free_on))
  end

  # The taxes the provider says a redemption today would withhold.
  def holding_reported_taxes_label(term)
    return nil if term.income_tax_amount.nil? && term.iof_amount.nil?

    currency = term.currency.presence || term.account.currency
    t("holding_terms.redemption.reported_taxes",
      income_tax: format_money(Money.new(term.income_tax_amount || 0, currency)),
      iof: format_money(Money.new(term.iof_amount || 0, currency)))
  end

  private
    def holding_tax_percentage(value)
      number_to_percentage(value, precision: 1, strip_insignificant_zeros: true)
    end

    def holding_rate_percentage(value)
      number_to_percentage(value, precision: 2, strip_insignificant_zeros: true)
    end
end
