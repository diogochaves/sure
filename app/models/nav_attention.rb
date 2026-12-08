# What each main nav entry has waiting for the user, drawn as a dot on its
# icon. A dot means there is something to act on: destructive when it is
# already late or over, warning when it is new or coming due. With nothing
# waiting an entry carries no dot, so a dot is always worth a click.
#
# Counts are scoped as the pages they lead to: transactions the user can
# annotate, bills on accounts they can see, their own (or the household)
# budget.
class NavAttention
  # `counts` keeps the urgent reasons first, so a tooltip leads with them.
  Signal = Data.define(:tone, :counts) do
    def self.from(urgent: {}, pending: {})
      urgent = urgent.select { |_, count| count.positive? }
      pending = pending.select { |_, count| count.positive? }
      return nil if urgent.empty? && pending.empty?

      new(tone: urgent.any? ? :destructive : :warning, counts: urgent.merge(pending))
    end
  end

  # Budget spending and goal pace are worked out in Ruby across the month's
  # entries, too slow for a page load. NavAttentionPlanJob works them out
  # and stores them with the data version they were read at; a page shows
  # the stored counts and asks for a refresh when they are older than the
  # data or than this, which covers what the version can't see (the date a
  # goal falls behind on).
  PLAN_REFRESH_AFTER = 15.minutes

  # Bills further out than this aren't due yet, whatever their notify window.
  BILLS_LOOKAHEAD = 90.days

  def initialize(family:, user:)
    @family = family
    @user = user
  end

  # The review queue ships as a preview feature: without it the user has no
  # way to clear the dot.
  def transactions
    return nil unless user.preview_features_enabled?

    entries = family.entries.joins(:account).merge(Account.annotatable_by(user))
    Signal.from(pending: { unreviewed: entries.awaiting_review_count })
  end

  # Overdue bills, bills coming due that won't pay themselves, and detected
  # series waiting to be confirmed. Autopay bills still count once overdue:
  # a payment that should have happened and didn't is worth a look.
  def bills
    return nil if family.recurring_transactions_disabled?

    series = family.recurring_transactions.payable.accessible_by(user)
    open = family.recurring_occurrences.open_status
                 .where(recurring_transaction_id: series.select(:id))
                 .where("due_on <= ?", Date.current + BILLS_LOOKAHEAD)
                 .eager_load(:recurring_transaction)
                 .to_a

    Signal.from(
      urgent: { overdue_bills: open.count(&:overdue?) },
      pending: {
        due_bills: open.count { |occurrence| occurrence.due? && !occurrence.recurring_transaction.autopay? },
        suggested_bills: family.recurring_transactions.accessible_by(user).suggested.not_typed_income.count
      }
    )
  end

  def plan
    counts = plan_counts
    Signal.from(urgent: counts.slice(:over_budget), pending: counts.slice(:behind_goals)) if counts
  end

  # The Budgets entry users without the Plan hub see: only the budget half.
  def budgets
    counts = plan_counts
    Signal.from(urgent: counts.slice(:over_budget)) if counts
  end

  def refresh_plan!
    version = plan_version
    counts = { over_budget: over_budget_count, behind_goals: Goal.active_prepared_for(family).count(&:behind_pace?) }
    Rails.cache.write(plan_cache_key, { version: version, counts: counts, at: Time.current })
  end

  private
    attr_reader :family, :user

    # Stale counts are shown while the refresh runs rather than none: a dot
    # that blinks off after every edit would say nothing was waiting.
    def plan_counts
      return @plan_counts if defined?(@plan_counts)

      stored = Rails.cache.read(plan_cache_key)
      if stored.nil? || stored[:version] != plan_version || stored[:at] < PLAN_REFRESH_AFTER.ago
        NavAttentionPlanJob.perform_later(family_id: family.id, user_id: user.id)
      end

      @plan_counts = stored&.dig(:counts)
    end

    # Parent lines, as the budget page and its insight count them: a
    # subcategory over its own limit already shows on its parent.
    def over_budget_count
      budget = Budget.find_existing(family, start_date: Date.current, user: user)
      return 0 unless budget&.initialized?

      budget.budget_categories.reject(&:subcategory?).count(&:over_budget_with_budget?)
    end

    def plan_cache_key
      "nav_attention/plan/v1/#{family.id}/#{user.id}"
    end

    # What the counts are read from, in one query: it runs on every page.
    def plan_version
      @plan_version ||= begin
        versions = {
          entries: Entry.joins(:account).where(accounts: { family_id: family.id }),
          accounts: Account.where(family_id: family.id),
          categories: Category.where(family_id: family.id),
          budgets: Budget.where(family_id: family.id),
          budget_categories: BudgetCategory.joins(:budget).where(budgets: { family_id: family.id }),
          goals: Goal.where(family_id: family.id),
          account_shares: AccountShare.where(user_id: user.id)
        }.map do |name, relation|
          "(#{relation.select(Arel.sql("count(*) || '-' || coalesce(max(#{name}.updated_at)::text, '')")).to_sql}) AS #{name}"
        end

        [ Date.current, *ActiveRecord::Base.connection.select_rows("SELECT #{versions.join(', ')}").first ].join("/")
      end
    end
end
