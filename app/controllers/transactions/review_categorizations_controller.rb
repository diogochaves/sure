# "Categorize with AI" on the review queue: sends the queue's uncategorized rows
# to the AI categorizer. The rows stay in the queue; the AI's category is a
# suggestion the user still reviews (Entry::Reviewable, Transaction::CategoryOrigin).
class Transactions::ReviewCategorizationsController < ApplicationController
  before_action :require_preview_features!

  def create
    availability = Ai.availability(:categorize, family: Current.family, user: Current.user)
    unless availability.available?
      redirect_back_or_to transactions_path, alert: availability.message_for(Current.user)
      return
    end

    # "Try again" (after the household notes changed, say) sends the ones the AI left blank too.
    scope = params[:retry].present? ? Current.annotatable_entries.awaiting_review_uncategorized : Current.annotatable_entries.awaiting_review_ai_untried
    transaction_ids = scope.pluck(:entryable_id)
    if transaction_ids.empty?
      redirect_back_or_to transactions_path, notice: t(".nothing")
      return
    end

    Current.family.auto_categorize_transactions_later(Transaction.where(id: transaction_ids))
    redirect_back_or_to transactions_path, notice: t(".started", count: transaction_ids.size)
  end
end
