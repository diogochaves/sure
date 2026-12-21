# Works out the Plan nav dot's counts off the request (see NavAttention).
class NavAttentionPlanJob < ApplicationJob
  queue_as :low_priority
  sidekiq_options lock: :until_executed, on_conflict: :log

  def perform(family_id:, user_id:)
    user = User.find_by(id: user_id, family_id: family_id)
    return unless user

    NavAttention.new(family: user.family, user: user).refresh_plan!
  end
end
