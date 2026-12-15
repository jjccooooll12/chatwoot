require 'base64'
require 'net/http'
require 'stringio'

class Conversations::AiDraft
  WORKER_URI = URI('http://172.18.0.1:8790/draft').freeze
  # The worker runs a full agent session (25 minutes at most), so every limit here sits above that.
  READ_TIMEOUT = 29.minutes.to_i
  JOB_TTL = 32.minutes.to_i
  MAX_PREVIEWS = 8
  MAX_PREVIEW_BYTES = 2.megabytes
  MAX_FILES = 10
  MAX_RESPONSE_BYTES = 48.megabytes

  def self.webhook_token(account)
    account.webhooks.filter_map do |webhook|
      webhook.url.match(%r{\Ahttps://[^/]+/chat-agent-hook/([a-zA-Z0-9_-]+)\z})&.[](1)
    end.first
  end

  def self.enqueue(conversation_id, user_id, request = nil)
    key = lock_key(conversation_id)
    token = SecureRandom.uuid
    return unless Redis::Alfred.set(key, token, nx: true, ex: JOB_TTL)

    Conversations::AiDraftJob.perform_later(conversation_id, user_id, token, request)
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

  # request: nil (AI Draft button), a revision of a draft note, or { 'prompt' => text } (Prompt button)
  def perform(request = nil)
    return perform_prompt(request['prompt']) if request&.key?('prompt')

    perform_draft(request)
  rescue Conversations::AiDraftNote::Conflict
    'stale'
  end

  private

  def perform_draft(revision)
    review = Conversations::AiDraftNote.find(@conversation, revision.fetch('note_id')) if revision
    review&.validate_version!(revision.fetch('version'))
    latest_public_id = public_messages.maximum(:id)
    return 'empty' if latest_public_id.nil?

    edit = review&.revision_context(revision.fetch('feedback'))
    result = request_agent(revision: edit)
    (review || Conversations::AiDraftNote.new(@conversation)).write!(
      user: @user, result: result, public_id: latest_public_id, expected_version: revision&.fetch('version')
    )
    'ready'
  end

  # The agent either writes a customer reply, which replaces the draft waiting on the ticket, or answers the agent who asked.
  def perform_prompt(text)
    public_id = public_messages.maximum(:id).to_i
    current = Conversations::AiDraftNote.pending(@conversation)
    version = current&.review&.fetch('version')
    result = request_agent(prompt: { text: text }.merge(current&.revision_context || {}))

    if result[:draft].blank?
      Conversations::AiDraftNote.new(@conversation).write_answer!(user: @user, prompt: text, result: result)
      return 'answered'
    end

    (current || Conversations::AiDraftNote.new(@conversation)).write!(
      user: @user, result: result, public_id: public_id, expected_version: version
    )
    'ready'
  end

  def public_messages
    @conversation.messages.where(private: false, message_type: [:incoming, :outgoing])
  end

  # The agent reads the ticket, its files and the customer's orders itself.
  def request_agent(revision: nil, prompt: nil)
    token = self.class.webhook_token(@conversation.account)
    raise 'AI draft worker is not configured' if token.blank?

    request = Net::HTTP::Post.new(WORKER_URI, 'Content-Type' => 'application/json', 'X-Chat-Agent-Token' => token)
    request.body = {
      revision: revision,
      prompt: prompt,
      conversation_id: @conversation.id,
      ticket_number: @conversation.additional_attributes['ticket_number'],
      channel: @conversation.inbox.channel_type
    }.to_json

    body = +''
    Net::HTTP.start(WORKER_URI.host, WORKER_URI.port, open_timeout: 5, read_timeout: READ_TIMEOUT) do |http|
      http.request(request) do |response|
        raise "AI draft worker returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        response.read_body do |chunk|
          body << chunk
          raise 'AI draft response is too large' if body.bytesize > MAX_RESPONSE_BYTES
        end
      end
    end

    result = JSON.parse(body)
    draft = result['draft'].to_s.strip
    answer = prompt ? result['answer'].to_s.strip : ''
    raise 'AI draft worker returned invalid text' if [draft, answer].one?(&:present?) == false || (draft + answer).length > 10_000

    previews = result.fetch('previews', [])
    raise 'AI draft worker returned invalid previews' unless previews.is_a?(Array) && previews.size <= MAX_PREVIEWS

    {
      draft: draft,
      answer: answer,
      previews: previews.map { |preview| preview_upload(preview) },
      keep_previews: (revision || prompt&.dig(:draft)).present? && result['keep_previews'] == true,
      points: Array(result['review_points']).grep(String).first(12).map { |point| point.squish.truncate(700) },
      production_files: Array(result['production_files']).first(MAX_FILES).map { |file| production_upload(file) }
    }
  end

  def preview_upload(preview)
    filename = preview.fetch('filename')
    unless filename.match?(/\A[a-z0-9][a-z0-9-]{0,88}\.png\z/)
      raise 'AI draft worker returned an invalid preview filename'
    end

    data = Base64.strict_decode64(preview.fetch('data'))
    unless data.bytesize.between?(24, MAX_PREVIEW_BYTES) && data.start_with?("\x89PNG\r\n\x1a\n".b)
      raise 'AI draft worker returned an invalid PNG preview'
    end

    { io: StringIO.new(data), filename: filename, content_type: 'image/png' }
  end

  def production_upload(file)
    data = Base64.strict_decode64(file.fetch('data'))
    filename = File.basename(file.fetch('filename').to_s)
    content_type = Marcel::MimeType.for(StringIO.new(data), name: filename)
    unless data.present? && %w[image/png image/jpeg image/svg+xml application/pdf].include?(content_type)
      raise 'AI draft worker returned an invalid production file'
    end

    { io: StringIO.new(data), filename: filename, content_type: content_type }
  end
end
