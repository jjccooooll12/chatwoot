class Conversations::AiDraftDeliveryJob < ApplicationJob
  queue_as :low

  def perform(note_id, message_id, check = 0)
    note = Message.find_by(id: note_id, private: true)
    return unless note

    conversation = note.conversation
    message = conversation.messages.find_by(id: message_id, private: false, message_type: :outgoing)
    return unless message

    conversation.with_lock do
      review = Conversations::AiDraftNote.new(conversation, note.reload)
      state = review.review
      delivery = state&.fetch('delivery', nil)
      return unless delivery && delivery['message_id'] == message.id && delivery['status'] == 'queued'

      status = delivery_status(message)
      if status.nil? && check < 12
        self.class.set(wait: 10.seconds).perform_later(note_id, message_id, check + 1)
        next
      end

      review.save_delivery(state, delivery.merge('status' => status || 'unconfirmed'))
      latest = conversation.messages.where(private: false, message_type: [:incoming, :outgoing]).maximum(:id)
      conversation.pending! if status == 'sent' && latest == message.id && conversation.open?
    end
  end

  private

  def delivery_status(message)
    return 'failed' if message.failed? || message.content_attributes['external_error'].present?
    return 'sent' if message.source_id.present?

    nil
  end
end
