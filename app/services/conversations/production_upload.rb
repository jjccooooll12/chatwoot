require 'base64'
require 'net/http'

# "Upload & send to 2A" under a PRODUCTION FILE note: the PNG becomes a new version of its Magento sub-order, with the
# specs stored on the note, and the order moves to 2A. The worker next to Chatwoot talks to the shop.
class Conversations::ProductionUpload
  KEY = 'peach_production'.freeze
  WORKER_URI = URI('http://172.18.0.1:8790/production').freeze
  # A check answers a web request, which may take 15 seconds at most; the upload runs in a job.
  CHECK_TIMEOUT = 13
  APPLY_TIMEOUT = 170
  # A job that died never reports back, so the button comes back after this.
  STALE_AFTER = 5.minutes
  MAX_BYTES = 25.megabytes
  NOTE = /\A\W*PRODUCTION FILE/
  ORDER = /(?<!\d)\d{9}-\d{2}(?!\d)/
  UNREACHABLE = 'The shop could not be reached. Try again.'.freeze
  UNKNOWN_RESULT = 'The shop did not confirm the upload. Look at the order in Magento before you try again.'.freeze

  class Error < StandardError; end

  def self.find(conversation, note_id, attachment_id)
    note = conversation.messages.where(private: true, message_type: :outgoing).find(note_id)
    upload = new(note, note.attachments.find(attachment_id))
    raise ActiveRecord::RecordNotFound unless upload.available?

    upload
  end

  def initialize(note, attachment)
    @note = note
    @attachment = attachment
  end

  def available?
    return false unless @attachment.file.attached? && @attachment.file.content_type == 'image/png'

    files.any? ? listed.present? : NOTE.match?(@note.content.to_s)
  end

  def check(options)
    request(options, apply: false, timeout: CHECK_TIMEOUT)
  rescue Timeout::Error, SystemCallError, SocketError, EOFError
    raise Error, UNREACHABLE
  end

  # Marks the file as being uploaded. The token ties the upload to what was checked and approved.
  def start!(user, options, token)
    @note.with_lock do
      raise Error, 'This file is already being uploaded.' if running?
      raise Error, 'This file is already on its order.' if entry&.dig('status') == 'done'

      save_entry('status' => 'running', 'at' => Time.current.to_i, 'user' => user.name)
    end
    Conversations::ProductionUploadJob.perform_later(@note.id, @attachment.id, user.id, options, token)
  end

  def perform(user, options, token)
    result = request(options, apply: true, timeout: APPLY_TIMEOUT, user: user.name, expected: token)
    if result['applied']
      finish('done', user, result.slice('order', 'version', 'state', 'warnings', 'error').compact)
    else
      finish('failed', user, 'error' => result['error'].to_s.truncate(700))
    end
  rescue StandardError => e
    Rails.logger.warn("[Production upload] Note #{@note.id}: #{e.class}")
    finish('failed', user, 'error' => e.is_a?(Error) ? e.message : UNKNOWN_RESULT)
  end

  private

  def state
    @note.content_attributes[KEY] || {}
  end

  def files
    Array(state['files'])
  end

  def listed
    files.find { |file| file['name'] == @attachment.file.filename.to_s }
  end

  def entry
    Array(state['uploads']).find { |upload| upload['attachment_id'] == @attachment.id }
  end

  def running?
    entry&.dig('status') == 'running' && entry['at'].to_i > STALE_AFTER.ago.to_i
  end

  def finish(status, user, details)
    @note.with_lock { save_entry({ 'status' => status, 'at' => Time.current.to_i, 'user' => user.name }.merge(details)) }
  end

  def save_entry(details)
    others = Array(state['uploads']).reject { |upload| upload['attachment_id'] == @attachment.id }
    uploads = others + [{ 'attachment_id' => @attachment.id }.merge(details)]
    @note.update!(content_attributes: @note.content_attributes.merge(KEY => state.merge('uploads' => uploads)))
  end

  # The number typed in the dialog wins, then the note's own specs, the file name, the note's title and the ticket's order.
  def order(options, specs)
    options['order'].presence || specs['order'].presence || @attachment.file.filename.to_s[ORDER] ||
      @note.content.to_s.lines.first.to_s[ORDER] || @note.conversation.custom_attributes['magento_order_increment_id'].to_s
  end

  def request(options, apply:, timeout:, **extra)
    raise Error, 'The file is too large.' if @attachment.file.byte_size > MAX_BYTES

    specs = (listed&.dig('specs') || {}).merge({ 'denier' => options['denier'].presence&.to_i }.compact)
    call(timeout, extra.merge(
                    apply: apply, order: order(options, specs), specs: specs.except('order'), email: @note.conversation.contact&.email,
                    name: @attachment.file.filename.to_s, png: @attachment.file.blob.open { |file| Base64.strict_encode64(file.read) }
                  ))
  end

  def call(timeout, body)
    token = Conversations::AiDraft.webhook_token(@note.account)
    raise Error, 'The upload service is not configured.' if token.blank?

    post = Net::HTTP::Post.new(WORKER_URI, 'Content-Type' => 'application/json', 'X-Chat-Agent-Token' => token)
    post.body = body.to_json
    response = Net::HTTP.start(WORKER_URI.host, WORKER_URI.port, open_timeout: 5, read_timeout: timeout, max_retries: 0) do |http|
      http.request(post)
    end
    return JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)

    raise Error, body[:apply] ? UNKNOWN_RESULT : UNREACHABLE
  end
end
