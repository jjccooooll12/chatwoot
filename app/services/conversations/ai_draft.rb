require 'base64'
require 'net/http'
require 'stringio'

class Conversations::AiDraft
  WORKER_URI = URI('http://172.18.0.1:8790/draft').freeze
  JOB_TTL = 15.minutes.to_i
  MAX_SOURCE_IMAGES = 8
  MAX_SOURCE_BYTES = 10.megabytes
  MAX_PREVIEWS = 4
  MAX_PREVIEW_BYTES = 2.megabytes
  SOURCE_IMAGE_TYPES = %w[image/png image/jpeg image/webp image/gif image/tiff image/bmp].freeze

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
    public = public_messages.reorder(id: :desc).limit(30)
                           .includes(attachments: { file_attachment: :blob }).to_a
    return 'empty' if public.empty?

    # Internal notes often hold the approved artwork, dimensions, and owner
    # decisions that make a useful reply possible. Give the draft agent recent
    # notes as clearly marked internal context, never as customer messages.
    notes = @conversation.messages.where(private: true, message_type: :outgoing)
                       .reorder(id: :desc).limit(10)
                       .includes(attachments: { file_attachment: :blob }).to_a
    messages = (public.reverse + notes.reverse).sort_by(&:id)
    latest_public_id = public.first.id

    draft, previews, preview_status = request_draft(messages)
    return 'stale' unless public_messages.maximum(:id) == latest_public_id

    content = "**AI draft for review**\n\n#{draft}"
    content += "\n\n---\n**Preview for agent review:** #{preview_status}" if preview_status.present?

    Messages::MessageBuilder.new(
      @user, @conversation,
      { content: content, private: true, message_type: 'outgoing', attachments: previews }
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
      preview_output: true,
      source_images: source_images(messages),
      conversation_id: @conversation.id,
      ticket_number: @conversation.additional_attributes['ticket_number'],
      subject: @conversation.additional_attributes['mail_subject'].to_s.truncate(500),
      customer_name: @conversation.contact.name.to_s.truncate(200),
      labels: @conversation.cached_label_list_array,
      channel: @conversation.inbox.channel_type,
      messages: messages.map { |message| transcript_entry(message) }
    }.to_json

    body = +''
    Net::HTTP.start(WORKER_URI.host, WORKER_URI.port, open_timeout: 5, read_timeout: 440) do |http|
      http.request(request) do |response|
        raise "AI draft worker returned #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        response.read_body do |chunk|
          body << chunk
          raise 'AI draft response is too large' if body.bytesize > 12.megabytes
        end
      end
    end

    result = JSON.parse(body)
    draft = result.fetch('draft').to_s.strip
    raise 'AI draft worker returned invalid text' if draft.blank? || draft.length > 10_000

    previews = result.fetch('previews', [])
    raise 'AI draft worker returned invalid previews' unless previews.is_a?(Array) && previews.size <= MAX_PREVIEWS

    [draft, previews.map { |preview| preview_upload(preview) }, result['preview_status'].to_s.truncate(500)]
  end

  def source_images(messages)
    remaining = MAX_SOURCE_BYTES
    images = []
    messages.reverse_each do |message|
      message.attachments.each do |attachment|
        next unless attachment.file.attached?

        file = attachment.file.blob
        next unless SOURCE_IMAGE_TYPES.include?(file.content_type) && file.byte_size.between?(1, remaining)

        images << {
          id: attachment.id, message_id: message.id, filename: file.filename.to_s.truncate(180),
          data: Base64.strict_encode64(file.download)
        }
        remaining -= file.byte_size
        return images if images.size == MAX_SOURCE_IMAGES || remaining.zero?
      rescue ActiveStorage::FileNotFoundError
        next
      end
    end
    images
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

  def transcript_entry(message)
    text = message.content.to_s.split(/\nOn .* wrote:|\nFrom: .*/, 2).first.to_s
    direction = if message.private? && text.start_with?('**AI draft for review**')
                  'previous_ai_draft'
                elsif message.private?
                  'internal_note'
                else
                  message.message_type
                end

    {
      message_id: message.id,
      direction: direction,
      text: text.truncate(3_000),
      attachments: message.attachments.filter_map { |attachment| attachment.file.filename.to_s if attachment.file.attached? }
    }
  end
end
