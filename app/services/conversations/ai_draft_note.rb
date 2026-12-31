require 'digest'

class Conversations::AiDraftNote
  KEY = 'peach_ai_draft'.freeze
  ANSWER_HEADING = '**Agent answer**'.freeze
  LEGACY_HEADING = "**AI draft for review**\n\n".freeze
  HEADING = '**DRAFT REPLY for review (not sent):**'.freeze
  POINTS_HEADING = '**Points to check before sending**'.freeze
  FILES_HEADING = '**PRODUCTION FILE (raw, 300 DPI, actual size)**'.freeze
  EMAIL = 'Channel::Email'.freeze
  WIDGET = 'Channel::WebWidget'.freeze
  WHATSAPP = 'Channel::Whatsapp'.freeze
  CHANNELS = [EMAIL, WIDGET, 'Channel::TwilioSms', WHATSAPP].freeze
  OWNER_ID = 1
  WIDGET_SENDER_ID = 5
  # Lines that start a block of their own in markdown: a list item, quote, heading or rule.
  # A hard line break next to one of them shows up as a "\".
  LIST_ITEM = /\A[ \t]*(?:(?:[-*+\u2022]|\d+[.)])[ \t]+|>|[#]{1,6}[ \t]|(?:-{3,}|\*{3,}|_{3,})[ \t]*\z)/
  # The agent sometimes types the line break markers itself; this class adds them where they are needed.
  # A code fence has no use in a reply, and the markers after one would show up as text.
  TYPED_MARKER = /^[ \t]*(?:```|~~~).*\n?|[ \t]*\\+[ \t\r]*$/
  PREVIEW_LINE = /^\[\[PREVIEW(\d+)\]\]$/

  class Conflict < StandardError; end

  attr_reader :note

  def initialize(conversation, note = nil)
    @conversation = conversation
    @note = note
  end

  def self.find(conversation, id)
    note = conversation.messages.where(private: true, message_type: :outgoing).find(id)
    draft = new(conversation, note)
    raise ActiveRecord::RecordNotFound unless draft.review.present?

    draft
  end

  # The draft still waiting for approval, if the conversation has not moved on since.
  def self.pending(conversation)
    note = conversation.messages.where(private: true, message_type: :outgoing).reorder(id: :desc).limit(50)
                       .detect { |message| message.content_attributes[KEY].present? }
    return unless note

    draft = new(conversation, note)
    draft.validate_version!(draft.review['version'])
    draft
  rescue Conflict
    nil
  end

  def review
    return note.content_attributes[KEY] if note.content_attributes[KEY].present?
    return unless note.content.to_s.start_with?(LEGACY_HEADING)

    draft = note.content.delete_prefix(LEGACY_HEADING).split("\n\n---\n**Preview for agent review:**", 2).first
    images = preview_blobs
    draft = ([draft] + images.each_index.map { |index| "[[PREVIEW#{index + 1}]]" }).join("\n\n")
    {
      'version' => 'legacy',
      'draft' => draft,
      'public_id' => public_messages.where('id < ?', note.id).maximum(:id),
      'recipient' => recipient
    }
  end

  def validate_version!(version)
    state = review
    if state['version'] != version || state['delivery'].present? || state['public_id'].blank? ||
       state['public_id'] != latest_public_id || state['recipient'] != recipient
      raise Conflict, 'This draft has changed or the conversation has moved on.'
    end
  end

  def revision_context(feedback = nil)
    { draft: review.fetch('draft'), feedback: feedback, preview_count: preview_blobs.size }.compact
  end

  # Files that go with the reply as attachments. On the note they always have the type `file`, also when they
  # are pictures: `image` is for the previews shown inside the text.
  def reply_files
    note.attachments.order(:id).includes(file_attachment: :blob).filter_map do |attachment|
      attachment.file.blob if attachment.file_type == 'file' && attachment.file.attached?
    end
  end

  # The agent's reply to whoever used the Prompt button, when no customer reply was needed.
  def write_answer!(user:, prompt:, result:)
    images = result.fetch(:previews).map { |file| ActiveStorage::Blob.create_and_upload!(**file) }
    files = result.fetch(:production_files).map { |file| ActiveStorage::Blob.create_and_upload!(**file) }
    blobs = images + files
    points = result.fetch(:points).map { |point| "- #{point}" }.join("\n")
    quoted = prompt.lines.map { |line| "> #{line.chomp}" }.join("\n")
    content = [ANSWER_HEADING, quoted, display_body(result.fetch(:answer).gsub(TYPED_MARKER, ''), images), points.presence].compact.join("\n\n")
    Messages::MessageBuilder.new(user, @conversation, { content: content, private: true, message_type: 'outgoing',
                                                        content_attributes: production_attributes(files) })
                            .perform(reused_attachments: blobs)
  ensure
    blobs&.each { |blob| blob.purge_later unless blob.attachments.exists? }
  end

  def write!(user:, result:, public_id:, expected_version: nil)
    old_state = note ? review : {}
    draft = result.fetch(:draft).gsub(TYPED_MARKER, '')
    uploaded = []
    blobs = if result.fetch(:keep_previews)
              preview_blobs
            else
              result.fetch(:previews).each { |preview| uploaded << ActiveStorage::Blob.create_and_upload!(**preview) }
              uploaded.dup
            end
    files = result.fetch(:production_files).map { |file| ActiveStorage::Blob.create_and_upload!(**file) }
    uploaded.concat(files)
    reply_blobs = result.fetch(:attachments).map do |file|
      next file if file.is_a?(ActiveStorage::Blob)

      ActiveStorage::Blob.create_and_upload!(**file).tap { |blob| uploaded << blob }
    end
    state = {
      'version' => SecureRandom.uuid, 'draft' => draft, 'public_id' => public_id,
      'recipient' => recipient, 'points_id' => old_state['points_id'], 'files_id' => old_state['files_id'],
      'preview_widths' => result[:keep_previews] ? old_state['preview_widths'] : result[:preview_widths]
    }.compact

    @conversation.with_lock do
      raise Conflict unless public_id == latest_public_id

      if note
        note.reload
        validate_version!(expected_version)
      end

      body = visible_body(state, blobs)
      content = "#{HEADING}\n\n#{body}"
      if note
        note.assign_attributes(content: content, content_attributes: note.content_attributes.merge(KEY => state))
        unless result.fetch(:keep_previews)
          note.attachments.destroy(*note.attachments.select(&:image?))
          blobs.each { |blob| note.attachments.build(account: note.account, file_type: :image, file: blob) }
        end
        note.attachments.destroy(*note.attachments.select { |attachment| attachment.file_type == 'file' })
        build_reply_files(reply_blobs)
        note.save!
      else
        @note = Messages::MessageBuilder.new(
          user, @conversation,
          { content: content, private: true, message_type: 'outgoing', content_attributes: { KEY => state } }
        ).perform(reused_attachments: blobs)
        build_reply_files(reply_blobs)
        note.save!
      end

      linked = {
        'points_id' => update_points(user, result.fetch(:points), state['points_id']),
        'files_id' => update_files(user, files, state['files_id'])
      }
      note.update!(content_attributes: note.content_attributes.merge(KEY => state.merge(linked))) if linked != state.slice(*linked.keys)
    end
  ensure
    uploaded&.each { |blob| blob.purge_later unless blob.attachments.exists? }
  end

  def send_reply!(version)
    @conversation.with_lock do
      note.reload
      state = review
      if state['version'] == version && state['delivery'].present?
        next state.fetch('delivery')
      end

      validate_version!(version)
      raise Conflict, 'This inbox cannot send this draft.' unless CHANNELS.include?(channel)
      raise Conflict, 'This contact needs an email address.' if channel == EMAIL && @conversation.contact.email.blank?

      blobs = preview_blobs
      draft = state.fetch('draft')
      body = visible_body(state, blobs)
      if version != 'legacy' && note.content != "#{HEADING}\n\n#{body}"
        raise Conflict, 'The reply differs from the private note. Redraft it before sending.'
      end

      text = channel == EMAIL ? body : chat_body(draft, blobs)
      sender_id = channel == WIDGET ? WIDGET_SENDER_ID : OWNER_ID
      sender = @conversation.account.users.find(sender_id)
      files = (channel == EMAIL ? [] : blobs) + reply_files
      if channel == WHATSAPP
        # WhatsApp takes one file per message. The text goes last, with the last file.
        files[0...-1].each do |file|
          Messages::MessageBuilder.new(sender, @conversation, private: false, message_type: 'outgoing').perform(reused_attachments: [file])
        end
        files = files.last(1)
      end
      reply = Messages::MessageBuilder.new(sender, @conversation, content: text, private: false, message_type: 'outgoing')
                                      .perform(reused_attachments: files)
      delivery = { 'message_id' => reply.id, 'status' => channel == WIDGET ? 'sent' : 'queued' }
      save_delivery(state, delivery)
      follow_up_delivery(reply)
      delivery
    end
  end

  def save_delivery(state, delivery)
    content = note.content
    content = content.sub(HEADING, '**DRAFT REPLY for review (sent):**') if delivery['status'] == 'sent'
    note.update!(content: content, content_attributes: note.content_attributes.merge(KEY => state.merge('delivery' => delivery)))
  end

  private

  # A chat reply has no delivery to wait for, so an open chat goes to Pending here;
  # for the other channels the delivery job does it.
  def follow_up_delivery(reply)
    if channel == WIDGET
      @conversation.pending! if @conversation.open?
    else
      Conversations::AiDraftDeliveryJob.set(wait: 10.seconds).perform_later(note.id, reply.id)
    end
  end

  def channel
    @conversation.inbox.channel_type
  end

  def recipient
    Digest::SHA256.hexdigest([@conversation.inbox_id, @conversation.contact_id, @conversation.contact.email,
                              @conversation.contact.phone_number, @conversation.contact_inbox&.source_id].join('|'))
  end

  def public_messages
    @conversation.messages.where(private: false, message_type: [:incoming, :outgoing])
  end

  # 0 when nothing was sent or received yet (an order ticket that only has private notes).
  def latest_public_id
    public_messages.maximum(:id).to_i
  end

  def preview_blobs
    note.attachments.order(:id).includes(file_attachment: :blob).filter_map do |attachment|
      attachment.file.blob if attachment.image? && attachment.file.attached?
    end
  end

  def build_reply_files(blobs)
    blobs.each { |blob| note.attachments.build(account: note.account, file_type: :file, file: blob) }
  end

  def update_points(user, points, id)
    existing = @conversation.messages.where(private: true, message_type: :outgoing).find_by(id: id)
    if points.empty?
      existing&.update!(content: "#{POINTS_HEADING}\n\nNone.")
      return existing&.id
    end

    content = ([POINTS_HEADING, points.map { |point| "- #{point}" }.join("\n")]).join("\n\n")
    if existing
      existing.update!(content: content)
      return existing.id
    end

    Messages::MessageBuilder.new(user, @conversation, content: content, private: true, message_type: 'outgoing').perform.id
  end

  # A new version replaces the previous raw files; without new files the current note stays.
  def update_files(user, blobs, id)
    return id if blobs.empty?

    @conversation.messages.where(private: true, message_type: :outgoing).find_by(id: id)&.destroy!
    Messages::MessageBuilder.new(user, @conversation, { content: FILES_HEADING, private: true, message_type: 'outgoing',
                                                        content_attributes: production_attributes(blobs) })
                            .perform(reused_attachments: blobs).id
  end

  # The files that get the "Upload & send to 2A" button, each with what the agent knows about it.
  def production_attributes(blobs)
    return {} if blobs.empty?

    files = blobs.map { |blob| { 'name' => blob.filename.to_s, 'specs' => blob.metadata['production_specs'] || {} } }
    { Conversations::ProductionUpload::KEY => { 'files' => files } }
  end

  def validate_markers!(text, blobs)
    markers = text.scan(PREVIEW_LINE).flatten
    expected = blobs.each_index.map { |index| (index + 1).to_s }
    stray_marker = text.gsub(PREVIEW_LINE, '').match?(/\[\[PREVIEW\d*\]\]/)
    raise Conflict, 'The draft preview references do not match its files.' unless markers == expected && !stray_marker
  end

  def visible_body(state, blobs)
    widths = state['preview_widths'] || {}
    channel == EMAIL ? email_body(state['draft'], blobs, widths) : display_body(state['draft'], blobs, widths)
  end

  # widths: display width in px per preview number ({ '1' => 360 }), 640 when not given.
  def display_body(text, blobs, widths = {})
    validate_markers!(text, blobs)
    text.gsub(PREVIEW_LINE) do
      number = Regexp.last_match(1)
      blob = blobs.fetch(number.to_i - 1)
      path = Rails.application.routes.url_helpers.rails_blob_path(blob, only_path: true)
      "![](#{path}?cw_image_width=#{widths.fetch(number, 640)}px)"
    end
  end

  def email_body(text, blobs, widths = {})
    content = display_body(text, blobs, widths)
    base_url = ENV.fetch('FRONTEND_URL', 'https://support.peach-labels.com').delete_suffix('/')
    content = content.gsub(%r{!\[\]\(/rails/active_storage/}, "![](#{base_url}/rails/active_storage/")
    email_blocks(content).each_with_index.map do |lines, index|
      list = LIST_ITEM.match?(lines.first)
      if !list && lines[0...-1].any? { |line| line.match?(%r{https?://\S+\z}) }
        raise Conflict, 'Put web links on their own paragraphs.'
      end

      separator = if index.zero?
                    ''
                  elsif list
                    "\n\n"
                  else
                    "\n\n\\\n"
                  end
      separator + lines.join(list ? "\n" : "\\\n")
    end.join
  end

  # A list right under its intro line is a block of its own: a hard line break before or inside a list
  # shows up as a "\" in the email.
  def email_blocks(content)
    content.split(/\n[ \t]*\n/).flat_map do |paragraph|
      lines = paragraph.lines.map(&:rstrip).reject(&:empty?)
      lines.slice_when { |before, after| LIST_ITEM.match?(before) != LIST_ITEM.match?(after) }.to_a
    end
  end

  def chat_body(text, blobs)
    validate_markers!(text, blobs)
    text.gsub(PREVIEW_LINE, '').gsub(/\n{3,}/, "\n\n").strip
  end
end
