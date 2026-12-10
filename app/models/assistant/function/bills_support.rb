# frozen_string_literal: true

# Shared plumbing for the Bills tools. The Bills pages sit behind a per-family
# feature gate and a per-user account-access scope; tool calls never pass
# through those controllers, so every tool re-checks both here.
#
# Status vocabulary: these tools speak the UI's lifecycle words, not raw
# storage. Nothing in the app writes the stored value "paused" (the Pause
# button stores "inactive"), so "paused" here means the inactive+paused set,
# exactly as the All-bills filter treats it.
module Assistant::Function::BillsSupport
  # Mirrors BillsController::LIFECYCLE_STATUSES with the two review states.
  STATUS_VOCABULARY = {
    "active" => %w[active],
    "suggested" => %w[suggested],
    "paused" => %w[inactive paused],
    "ended" => %w[ended]
  }.freeze

  BANK_REFERENCE_DESCRIPTION = "A stable token from the bank's payment note (Verwendungszweck) for this bill, " \
                               "e.g. a contract or customer number. A payment on the bill's account whose note " \
                               "contains it matches this bill, whatever the amount or date, unless the bill is bound " \
                               "to a merchant and the payment carries a different one. Needs an account; not for " \
                               "income. Use something distinctive, at least 3 characters."

  REFERENCE_ONLY_DESCRIPTION = "With a bank_reference set: match payments by that reference alone and ignore " \
                               "the bill's name and merchant. Default false; has no effect without a reference."

  # How a bill recognizes its payments, beyond its name. A bank that rewords
  # the same payment every few months ("Pagamento de boleto SANASA ...", then
  # "Saída PAGAMENTOCONTA SANASA") never repeats a name, so the bill is bound
  # to a merchant instead, which rules can stamp on every variant. Utility
  # bills swing far past the 7.5% default band and get paid days early, so the
  # amount band and date window the matcher already reads are settable too.
  MAX_AMOUNT_TOLERANCE_PCT = 100
  MAX_MATCH_DAYS = 31

  MATCHING_PROPERTIES = {
    merchant_name: {
      type: "string",
      description: "Bind the bill to this merchant: a payment carrying it matches whatever its name says. " \
                   "An exact name from get_merchants, or a new name to create that merchant."
    },
    amount_strategy: {
      type: "string", enum: %w[fixed average last minimum variable],
      description: "What each cycle expects: the bill's amount (fixed), the average paid, the last paid, " \
                   "the amount as a floor (minimum): any payment at or above it matches, below it the tolerance applies, " \
                   "or an amount that varies every cycle (variable, e.g. a commission): the payment linked to a cycle settles it whatever it comes to."
    },
    amount_tolerance_pct: {
      type: "number", minimum: 0, maximum: MAX_AMOUNT_TOLERANCE_PCT,
      description: "How far, in percent of the expected amount, a payment may differ and still match (default 7.5)."
    },
    match_days_early: {
      type: "integer", minimum: 0, maximum: MAX_MATCH_DAYS,
      description: "Days before the due date a payment still counts for it (default 2)."
    },
    match_days_late: {
      type: "integer", minimum: 0, maximum: MAX_MATCH_DAYS,
      description: "Days after the due date a payment still counts for it (default 7)."
    }
  }.freeze

  private
    # Applies whichever MATCHING_PROPERTIES the call passed. Returns
    # [changed keys, nil] or [nil, error hash]; nothing is saved here, and the
    # first invalid value stops the call before the series is touched further.
    def apply_matching(series, params)
      changed = []

      if params.key?("merchant_name")
        merchant, error = resolve_merchant(params["merchant_name"], allow_clear: series.persisted?)
        return [ nil, error ] if error

        series.merchant = merchant
        changed << "merchant"
      end

      if params.key?("amount_strategy")
        strategy = params["amount_strategy"].to_s.presence_in(RecurringTransaction.amount_strategies.keys)
        unless strategy
          return [ nil, {
            error: "#{params["amount_strategy"].inspect} is not an amount strategy",
            hint: "Use one of: #{RecurringTransaction.amount_strategies.keys.join(', ')}."
          } ]
        end

        series.amount_strategy = strategy
        changed << "amount_strategy"
      end

      if params.key?("amount_tolerance_pct")
        pct = BigDecimal(params["amount_tolerance_pct"].to_s, exception: false)
        unless pct&.finite? && pct >= 0 && pct <= MAX_AMOUNT_TOLERANCE_PCT
          return [ nil, {
            error: "amount_tolerance_pct must be a number from 0 to #{MAX_AMOUNT_TOLERANCE_PCT}",
            hint: "Pass a percentage, e.g. 40 for 40%."
          } ]
        end

        series.amount_tolerance_pct = pct
        changed << "amount_tolerance_pct"
      end

      %w[match_days_early match_days_late].each do |key|
        next unless params.key?(key)

        days = Integer(params[key].to_s, exception: false)
        unless days && days >= 0 && days <= MAX_MATCH_DAYS
          return [ nil, {
            error: "#{key} must be a whole number of days from 0 to #{MAX_MATCH_DAYS}",
            hint: "Pass an integer."
          } ]
        end

        series.public_send("#{key}=", days)
        changed << key
      end

      [ changed, nil ]
    end

    # An existing merchant this user may assign wins; namesakes (a family
    # merchant and a provider's) are refused rather than picked between. An
    # unknown name becomes a family merchant, so a bill can be bound before
    # any transaction carries it. An empty name unbinds an existing bill.
    def resolve_merchant(name, allow_clear:)
      name = name.to_s.squish
      if name.blank?
        return [ nil, nil ] if allow_clear

        return [ nil, { error: "merchant_name is empty", hint: "Omit it, or pass the merchant's name." } ]
      end

      matches = family.assignable_merchants_for(user).where(name: name).limit(2).to_a
      return [ matches.first, nil ] if matches.size == 1

      if matches.size > 1
        return [ nil, {
          error: "More than one merchant is named #{name.inspect}",
          hint: "Ask the user which one they mean; this tool cannot pick between namesakes."
        } ]
      end

      merchant, _created = FamilyMerchant.find_or_create_with_name(family, name)
      [ merchant, nil ]
    end

    def serialize_matching(series)
      {
        merchant: series.merchant&.name,
        amount_strategy: series.amount_strategy,
        amount_tolerance_pct: series.amount_tolerance_pct.to_f,
        match_days_early: series.match_days_early,
        match_days_late: series.match_days_late
      }
    end

    def recurring_disabled?
      family.recurring_transactions_disabled?
    end

    def recurring_disabled_result
      {
        error: "Bills & recurring transactions are disabled for this family",
        hint: "Do not retry. Tell the user this feature is switched off under Settings -> Recurring transactions, and answer from transaction data instead."
      }
    end

    def accessible_series
      family.recurring_transactions.accessible_by(user)
    end

    def find_series(id)
      unless valid_uuid?(id)
        return [ nil, {
          error: "bill_id is not a valid id",
          hint: "Pass the exact id returned by get_bills."
        } ]
      end

      # find (not find_by): a missing or foreign id raises RecordNotFound,
      # which the tool caller converts into an error+hint result.
      [ accessible_series.find(id), nil ]
    end

    # The write tools' lookup. Reading a shared bill is fine; changing it is
    # not: sharing is per account, so a read-only share must not mutate the
    # series, exactly as RecurringTransactionsController#ensure_series_writable
    # enforces for the pages. Accountless series carry no account gate. The
    # bill is already visible to this user, so naming the reason leaks nothing.
    def find_writable_series(id)
      series, error = find_series(id)
      return [ nil, error ] if error

      if series.account_id.present? && !Account.writable_by(user).where(id: series.account_id).exists?
        return [ nil, {
          error: "#{series.display_name} is on an account shared with you read-only",
          hint: "You can read this bill but not change it. Do not retry."
        } ]
      end

      [ series, nil ]
    end

    def display_status(series)
      case series.status
      when "inactive", "paused" then "paused"
      else series.status
      end
    end

    def serialize_series(series)
      detection = RecurringTransaction::FrequencyPreset.detect(series)

      {
        id: series.id,
        name: series.display_name,
        bill_type: series.bill_type,
        status: display_status(series),
        amount: series.amount_money.abs.format,
        currency: series.currency,
        # The tools' frequency enum is PRESETS; an every-N cadence outside it
        # reads as custom there, as it did before the picker could set one.
        frequency: detection.key.presence_in(RecurringTransaction::FrequencyPreset::PRESETS) || "custom",
        next_due_date: series.next_due_date&.iso8601,
        autopay: series.autopay,
        detected_automatically: !series.manual,
        category: series.category&.name,
        account: account_ref(series.account),
        destination_account: account_ref(series.destination_account),
        monthly_equivalent: series.monthly_equivalent_amount&.abs&.format,
        payment_url: series.payment_url,
        bank_reference: series.bank_reference,
        reference_only: series.reference_only?
      }.compact
    end

    def serialize_occurrence(occurrence)
      return nil if occurrence.nil?

      # Read once, derive locally: resolved_expected_amount is unmemoized and
      # can cost two queries per call under the `last` amount strategy.
      expected = occurrence.resolved_expected_amount
      paid = occurrence.confirmed_allocated

      # Nobody is paying a bill that isn't active, so its leftover reports the
      # pause, not a schedule state that calls it overdue.
      series = occurrence.recurring_transaction
      state = if occurrence.scheduled? && !series.active?
        display_status(series)
      else
        occurrence.derived_state.to_s
      end

      {
        due_on: occurrence.due_on.iso8601,
        effective_due_on: occurrence.effective_due_on.iso8601,
        state: state,
        expected: Money.new(expected, occurrence.currency).format,
        paid: Money.new(paid, occurrence.currency).format,
        remaining: Money.new([ expected - paid, 0 ].max, occurrence.currency).format,
        partially_paid: occurrence.scheduled? && paid.positive? && paid < expected
      }
    end

    def account_ref(account)
      return nil if account.nil?

      { id: account.id, name: account.name }
    end

    # One grouped SUM for the given occurrences, injected through the same
    # cache the list views use, so serialization issues no per-row queries.
    def preload_allocation_sums(occurrences)
      rows = occurrences.compact
      return if rows.empty?

      sums = RecurringAllocation.confirmed
                                .where(recurring_occurrence_id: rows.map(&:id))
                                .group(:recurring_occurrence_id)
                                .sum(:allocated_amount)

      rows.each { |occurrence| occurrence.cached_confirmed_allocated = sums[occurrence.id] || 0 }
    end

    # current_occurrence resolved from the preloaded association instead of
    # the model's per-series queries (100 series would mean 100 queries).
    def current_occurrence_from_loaded(series)
      occurrences = series.recurring_occurrences
      occurrences.select(&:scheduled?).min_by(&:due_on) ||
        occurrences.max_by(&:due_on)
    end

    # Spend commitments only: income is not spend and a transfer moves money
    # rather than spending it, so both stay out of any totals row.
    def spend_series?(series)
      !%w[income transfer].include?(series.bill_type)
    end

    # How far a price moved, as a signed percent of what it was. nil when
    # there is no previous amount to compare against.
    def percent_change(previous_amount, new_amount)
      previous = previous_amount.abs
      return nil if previous.zero?

      (((new_amount.abs - previous) / previous) * 100).round(1).to_f
    end
end
