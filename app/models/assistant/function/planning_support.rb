# Shared pieces of the planning tools (goals, category targets, ready to
# assign, card installments, extra income). Amounts go out as plain numbers
# rounded to the currency's precision, with the currency stated once.
module Assistant::Function::PlanningSupport
  private
    def amount(value, currency = family.currency)
      value = value.amount if value.is_a?(Money)
      value.to_d.round(Money::Currency.new(currency).default_precision).to_f
    end

    def error(key, message)
      { success: false, error: key, message: message }
    end

    def find_goal!(ref)
      ref = ref.to_s.strip
      raise Assistant::Error, "Each goal entry needs a goal name or id." if ref.blank?

      goal = valid_uuid?(ref) ? family.goals.find_by(id: ref) : nil
      goal ||= family.goals.where("LOWER(name) = ?", ref.downcase).first
      goal || raise(Assistant::Error, "Goal '#{ref}' not found. Use get_goals to list goals.")
    end

    def find_category!(ref)
      ref = ref.to_s.strip
      raise Assistant::Error, "A category name or id is required." if ref.blank?

      category = valid_uuid?(ref) ? family.categories.find_by(id: ref) : nil
      category ||= family.categories.where("LOWER(name) = ?", ref.downcase).first
      category || raise(Assistant::Error, "Category '#{ref}' not found. Use get_categories to list categories.")
    end
end
