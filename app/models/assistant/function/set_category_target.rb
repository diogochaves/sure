class Assistant::Function::SetCategoryTarget < Assistant::Function
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "set_category_target"
    end

    def description
      <<~INSTRUCTIONS
        Sets, changes or removes the dated savings target on a budget category:
        "R$ 3.000 by Dec 2027, every 12 months". A category has at most one
        target; setting one replaces it. The target belongs to the category,
        so every budget month reads it.

        Confirm the amount, month and repetition with the user before calling.

        Parameters:
        - `category` (required): category name (case-insensitive) or id.
        - `amount`: amount needed, in the family currency. Required unless removing.
        - `target_month`: "YYYY-MM" the amount is needed by. Required unless removing.
        - `repeat_every_months` (optional): start over every N months once the month passes (12 for yearly bills). Omit for a one-off.
        - `remove` (optional): true to delete the category's target.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[category],
      properties: {
        category: { type: "string", description: "Category name (exact, case-insensitive) or id." },
        amount: { type: "number", exclusiveMinimum: 0, description: "Amount needed, in the family currency." },
        target_month: { type: "string", description: "Month the amount is needed by, YYYY-MM." },
        repeat_every_months: { type: "integer", minimum: 1, maximum: CategoryTarget::MAX_REPEAT_MONTHS, description: "Repeat interval in months; omit for a one-off target." },
        remove: { type: "boolean", description: "Delete the category's target instead." }
      }
    )
  end

  def call(params = {})
    category = find_category!(params["category"])

    if params["remove"]
      return error("not_found", "#{category.name} has no target.") unless category.target

      category.target.destroy!
      return { success: true, category: category.name, removed: true }
    end

    unless params["target_month"].to_s.match?(/\A\d{4}-\d{2}\z/)
      return error("invalid_params", "target_month must be YYYY-MM.")
    end

    target = category.target || category.build_target(currency: family.currency)
    target.assign_attributes(amount: params["amount"], target_date: params["target_month"], repeat_every_months: params["repeat_every_months"])
    target.save!

    {
      success: true,
      category: category.name,
      amount: amount(target.amount, target.currency),
      target_month: target.target_date.strftime("%Y-%m"),
      repeat_every_months: target.repeat_every_months
    }
  rescue Assistant::Error => e
    error("invalid_params", e.message)
  rescue ActiveRecord::RecordInvalid => e
    error("validation_failed", e.record.errors.full_messages.join("; "))
  end
end
