# "I need this much in this category by that month" -- a sinking fund on a
# budget category (car maintenance, insurance, an annual tax). It belongs to
# the category, so every budget month that shows the category reads the same
# target; Progress works out what that month has to set aside.
#
# Categories are family-wide, so a target applies to whichever budget shows
# the category: the household budget and each personal budget measure it
# against their own rollover.
class CategoryTarget < ApplicationRecord
  include Monetizable

  # Presets offered by the form. Any positive interval is valid in the model.
  REPEAT_OPTIONS = [ 1, 2, 3, 6, 12, 24 ].freeze
  MAX_REPEAT_MONTHS = 120

  belongs_to :category

  monetize :amount

  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :currency, :target_date, presence: true
  validates :repeat_every_months,
            numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_REPEAT_MONTHS },
            allow_nil: true

  # Targets are by month. The form's month input sends "YYYY-MM", which the
  # date type cannot cast on its own.
  def target_date=(value)
    value = "#{value}-01" if value.is_a?(String) && value.match?(/\A\d{4}-\d{2}\z/)
    super(value)
    self[:target_date] = self[:target_date]&.beginning_of_month
  end

  def repeat_every_months=(value)
    super(value.presence)
  end

  def repeats?
    repeat_every_months.present?
  end

  # The date this target is due for a budget starting in `month`. A repeating
  # target whose date has passed moves forward by whole intervals to the
  # first occurrence on or after that month; a one-off target keeps its date,
  # which then lies in the past.
  def due_date_for(month)
    month = month.beginning_of_month
    return target_date unless repeats? && target_date < month

    behind = self.class.months_between(target_date, month)
    target_date >> (behind.fdiv(repeat_every_months).ceil * repeat_every_months)
  end

  # What a budget month has to set aside for this target. Nil when the
  # target cannot be expressed in the budget's currency.
  def progress_for(budget_category)
    Progress.new(self, budget_category)
  rescue Money::ConversionError
    nil
  end

  def self.months_between(from, to)
    (to.year * 12 + to.month) - (from.year * 12 + from.month)
  end
end
