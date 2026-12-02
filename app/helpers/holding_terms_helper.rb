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
    parts << t("holding_terms.rate.annual", rate: holding_rate_percentage(fixed)) if fixed

    parts.join(" + ").presence
  end

  def holding_liquidity_override_options
    [
      [ t("holding_terms.override.derived"), "" ],
      [ t("holding_terms.override.daily"), "daily" ],
      [ t("holding_terms.override.at_maturity"), "at_maturity" ]
    ]
  end

  private
    def holding_rate_percentage(value)
      number_to_percentage(value, precision: 2, strip_insignificant_zeros: true)
    end
end
