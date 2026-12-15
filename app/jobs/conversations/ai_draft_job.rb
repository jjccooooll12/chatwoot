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

    Conversations::AiDraft.new(conversation, user).perform(request)
  rescue StandardError => e
    Rails.logger.warn("[AI draft] Conversation #{conversation_id}: #{e.class}")
    'failed'
  end
end
