module CategoryTargetsHelper
  STATUS_TONES = {
    funded: :success,
    covered: :success,
    underfunded: :warning,
    overdue: :error
  }.freeze

  STATUS_ICONS = {
    funded: "check-circle",
    covered: "check-circle",
    underfunded: "alert-triangle",
    overdue: "alert-circle"
  }.freeze

  def category_target_repeat_label(months)
    if months.nil?
      t("budget_categories.targets.repeat.none")
    elsif (months % 12).zero?
      t("budget_categories.targets.repeat.every_n_years", count: months / 12)
    else
      t("budget_categories.targets.repeat.every_n_months", count: months)
    end
  end

  def category_target_status_pill(progress)
    render DS::Pill.new(
      label: t("budget_categories.targets.status.#{progress.status}"),
      tone: STATUS_TONES.fetch(progress.status),
      icon: STATUS_ICONS.fetch(progress.status),
      marker: false
    )
  end

  # "R$ 700 by Feb 2027", the due date being the one this month counts towards.
  def category_target_summary(progress)
    t("budget_categories.targets.summary",
      amount: format_money(progress.amount),
      date: l(progress.due_date, format: :short_month_year))
  end
end
