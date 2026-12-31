class Conversations::ProductionUploadJob < ApplicationJob
  queue_as :high

  def perform(note_id, attachment_id, user_id, options, token)
    note = Message.find(note_id)
    Conversations::ProductionUpload.new(note, note.attachments.find(attachment_id)).perform(User.find(user_id), options, token)
  end
end
