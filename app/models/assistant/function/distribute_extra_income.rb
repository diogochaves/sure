class Assistant::Function::DistributeExtraIncome < Assistant::Function
  include Assistant::Function::PlanningSupport

  class << self
    def name
      "distribute_extra_income"
    end

    def description
      <<~INSTRUCTIONS
        Shares an income transaction in a cash account out to goals by the
        extra income rule (see get_goals): refill goals first, then the
        percentages. Each part becomes an earmark of that goal on the account
        the money landed in; no money moves. What no goal takes stays ready
        to assign.

        Without `apply` it only previews the split. Show the preview to the
        user and call again with `apply: true` only once they confirm. A
        transaction is distributed once; `undo: true` takes a distribution
        back.

        Parameters:
        - `transaction_id` (required): the income transaction's id (get_transactions).
        - `apply` (optional): true to record the distribution.
        - `undo` (optional): true to undo an earlier distribution.
      INSTRUCTIONS
    end
  end

  def strict_mode?
    false
  end

  def params_schema
    build_schema(
      required: %w[transaction_id],
      properties: {
        transaction_id: { type: "string", description: "Id of the income transaction." },
        apply: { type: "boolean", description: "Record the distribution instead of previewing it." },
        undo: { type: "boolean", description: "Undo an earlier distribution of this transaction." }
      }
    )
  end

  def call(params = {})
    entry = find_entry(params["transaction_id"])
    return error("not_found", "Transaction not found.") unless entry

    distribution = Goal::ExtraDistribution.new(entry)
    unless params["undo"] || Goal::ExtraDistribution.distributable?(entry)
      return error("not_distributable", "Only posted income into a cash account can be distributed.")
    end

    if params["apply"] || params["undo"]
      unless entry.account.permission_for(user).in?([ :owner, :full_control ])
        return error("not_allowed", "You cannot edit this account.")
      end

      params["undo"] ? distribution.undo! : distribution.apply!
      return { success: true, undone: params["undo"].present?, transaction_id: entry.id }.merge(params["undo"] ? {} : payload(distribution))
    end

    { success: true, preview: true, already_distributed: distribution.distributed? }.merge(payload(distribution))
  rescue Goal::ExtraDistribution::Refused => e
    error(e.reason.to_s, e.reason.to_s.humanize)
  end

  private
    def find_entry(id)
      return nil unless valid_uuid?(id.to_s)

      family.entries.joins(:account).merge(Account.accessible_by(user)).find_by(id: id, entryable_type: "Transaction")
    end

    def payload(distribution)
      currency = distribution.currency
      {
        account: distribution.account.name,
        currency: currency,
        amount: amount(distribution.amount, currency),
        lines: distribution.lines.map do |line|
          {
            goal: line.goal.name,
            kind: line.kind,
            amount: amount(line.amount, currency),
            full: line.full,
            blocked: line.blocked
          }.compact
        end,
        unassigned: amount(distribution.unassigned_amount, currency)
      }
    end
end
