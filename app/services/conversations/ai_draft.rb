require 'net/http'

class Conversations::AiDraft
  WORKER_URI = URI('http://172.18.0.1:8790/draft').freeze
  JOB_TTL = 15.minutes.to_i

  def self.webhook_token(account)
    account.webhooks.filter_map do |webhook|
      webhook.url.match(%r{\Ahttps://[^/]+/chat-agent-hook/([a-zA-Z0-9_-]+)\z})&.[](1)
    end.first
  end

  def self.enqueue(conversation_id, user_id)
    key = lock_key(conversation_id)
    token = SecureRandom.uuid
    return unless Redis::Alfred.set(key, token, nx: true, ex: JOB_TTL)

    Conversations::AiDraftJob.perform_later(conversation_id, user_id, token)
  rescue StandardError
    Redis::Alfred.delete_if_equals(key, token)
    raise
  end

  def self.status(conversation_id)
    return 'running' if Redis::Alfred.get(lock_key(conversation_id))

    Redis::Alfred.get(status_key(conversation_id)) || 'idle'
  end

  def self.lock_key(conversation_id)
    "AI_DRAFT:LOCK:#{conversation_id}"
  end

  def self.status_key(conversation_id)
    "AI_DRAFT:STATUS:#{conversation_id}"
  end

  def initialize(conversation, user)
    @conversation = conversation
    @user = user
  end

  def perform
    messages = public_messages.reorder(id: :desc).limit(30).includes(attachments: { file_attachment: :blob }).to_a
    return 'empty' if messages.empty?

    draft = request_draft(messages.reverse)
    return 'stale' unless public_messages.maximum(:id) == messages.first.id

    Messages::MessageBuilder.new(
      @user, @conversation,
      { content: "**AI draft for review**\n\n#{draft}", private: true, message_type: 'outgoing' }
    ).perform
    'ready'
  end

  private

  def public_messages
    @conversation.messages.where(private: false, message_type: [:incoming, :outgoing])
  end

  def request_draft(messages)
    token = self.class.webhook_token(@conversation.account)
    raise 'AI draft worker is not configured' if token.blank?

    request = Net::HTTP::Post.new(WORKER_URI, 'Content-Type' => 'application/json', 'X-Chat-Agent-Token' => token)
    request.body = {
      subject: @conversation.additional_attributes['mail_subject'].to_s.truncate(500),
      labels: @conversation.cached_label_list_array,
      channel: @conversation.inbox.channel_type,
      messages: messages.map { |message| transcript_entry(message) }
    }.to_json

    response = Net::HTTP.start(WORKER_URI.host, WORKER_URI.port, open_timeout: 5, read_timeout: 440) { |http| http.request(request) }
    raise "AI draft worker returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    draft = JSON.parse(response.body).fetch('draft').to_s.strip
    raise 'AI draft worker returned invalid text' if draft.blank? || draft.length > 10_000

    draft
  end

  def transcript_entry(message)
    {
      direction: message.message_type,
      text: message.content.to_s.split(/\nOn .* wrote:|\nFrom: .*/, 2).first.to_s.truncate(3_000),
      attachments: message.attachments.filter_map { |attachment| attachment.file.filename.to_s if attachment.file.attached? }
    }
  end
end
