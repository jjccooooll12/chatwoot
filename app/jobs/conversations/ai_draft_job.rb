class Conversations::AiDraftJob < ApplicationJob
  queue_as :low

  def perform(conversation_id, user_id, token, request = nil)
    key = Conversations::AiDraft.lock_key(conversation_id)
    return unless Redis::Alfred.get(key) == token

    status = generate(conversation_id, user_id, request)
    Redis::Alfred.setex(Conversations::AiDraft.status_key(conversation_id), status, 1.hour.to_i)
    Redis::Alfred.delete_if_equals(key, token)
  end

  private

  def generate(conversation_id, user_id, request)
    user = User.find(user_id)
    conversation = Conversation.find(conversation_id)
    account_user = conversation.account.account_users.find_by!(user: user)
    context = { user: user, account: conversation.account, account_user: account_user }
    return 'failed' unless ConversationPolicy.new(context, conversation).show?

    status = Conversations::AiDraft.new(conversation, user).perform(request)
    log_failure(conversation, user, request, Conversations::AiDraftFailureNote::REASONS[status])
    status
  rescue StandardError => e
    Rails.logger.warn("[AI draft] Conversation #{conversation_id}: #{e.class}")
    log_failure(conversation, user, request, Conversations::AiDraftFailureNote.reason_for(e))
    'failed'
  end

  def log_failure(conversation, user, request, reason)
    return if reason.blank? || conversation.nil? || user.nil?

    Conversations::AiDraftFailureNote.new(conversation, user).add!(request, reason)
  rescue StandardError => e
    Rails.logger.warn("[AI draft] Conversation #{conversation.id}: failure note not saved: #{e.class}")
  end
end
