# frozen_string_literal: true

# Brings a linked account up to date with what the importer read: books its
# transactions, then sets its balance to the one Pluggy reports.
class PluggyAccount::Processor
  def initialize(pluggy_account)
    @pluggy_account = pluggy_account
  end

  # A failure is logged and answered, not raised, so the connection's other
  # accounts go on.
  # @return [Hash] `success`, as ProviderItem::Syncer counts failures
  def process
    # Taken before the import, which can cross midnight.
    today = Date.current
    # An account linked by hand can be in another currency until now.
    account.update!(currency: pluggy_account.currency) if account.currency != pluggy_account.currency

    complete = import_transactions
    update_balance(today, complete: complete)
    # An account that was not read is not a failure of this step: the importer
    # has reported it, unless Pluggy no longer lists it.
    { success: complete || not_read? }
  rescue => e
    log("Pluggy account #{pluggy_account.id} could not be processed", error_class: e.class.name, error: e.message)
    { success: false }
  end

  private

    attr_reader :pluggy_account

    def account
      @account ||= pluggy_account.current_account
    end

    # @return [Boolean] whether every row Pluggy sent is booked. Only then does
    #   the account count as read, which is where the next sync starts from.
    def import_transactions
      return false if not_read?

      result = PluggyAccount::Transactions::Processor.new(pluggy_account).process
      if result[:skipped_ids].any?
        log("Pluggy sent #{result[:skipped_ids].size} transactions without an id, an amount or a date; skipped", transaction_ids: result[:skipped_ids].first(10))
      end
      if result[:sign_mismatch_ids].any?
        log("Pluggy sent #{result[:sign_mismatch_ids].size} transactions whose type disagrees with their sign; booked by the sign", transaction_ids: result[:sign_mismatch_ids].first(10))
      end
      unless result[:success]
        log("#{result[:errors].size} of #{result[:total]} Pluggy transactions could not be booked", errors: result[:errors].first(10))
        return false
      end

      pluggy_account.update!(transactions_synced_at: Time.current)
      true
    end

    def not_read?
      pluggy_account.raw_transactions_payload.nil?
    end

    # Pluggy reports what a card owes as a positive balance, as Sure does. A
    # loan is negated to match.
    #
    # The balance is also kept as today's anchor, which the history is worked
    # out from. Where the instance reuses anchors, one from an earlier day
    # moves forward when the new entries explain the difference, which only a
    # complete import can tell.
    def update_balance(today, complete:)
      balance = pluggy_account.current_balance
      return if balance.nil?

      balance = -balance if account.accountable_type == "Loan"
      # The import may have left an unsaved entry in the loaded list, which
      # saving the account would validate.
      account.entries.reset
      account.update!(balance: balance, cash_balance: balance)
      result = account.set_current_balance(balance, date: today, schedule_sync: false, reuse_explained_anchor: complete)
      raise result.error unless result.success?
    end

    def log(message, **metadata)
      DebugLogEntry.capture(
        category: "provider_sync_error", level: "warn", message: message, source: self.class.name, provider_key: "pluggy",
        family: pluggy_account.pluggy_item.family, account_provider: pluggy_account.account_provider,
        metadata: { pluggy_account_id: pluggy_account.id, **metadata }
      )
    end
end
