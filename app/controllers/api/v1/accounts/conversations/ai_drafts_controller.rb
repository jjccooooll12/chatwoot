class Api::V1::Accounts::Conversations::AiDraftsController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_available

  def show
    render json: { status: Conversations::AiDraft.status(@conversation.id) }
  end

  def create
    Conversations::AiDraft.enqueue(@conversation.id, Current.user.id)
    render json: { status: Conversations::AiDraft.status(@conversation.id) }, status: :accepted
  end

  def prompt
    text = params.require(:prompt).to_s.strip
    return head :unprocessable_entity if text.blank? || text.length > 5000

    files = Array(params[:files])
    return head :unprocessable_entity unless acceptable_files?(files)

    blobs = files.map do |file|
      ActiveStorage::Blob.create_and_upload!(io: file, filename: file.original_filename, content_type: file.content_type)
    end
    job = Conversations::AiDraft.enqueue(@conversation.id, Current.user.id, { 'prompt' => text, 'blob_ids' => blobs.map(&:id) })
    unless job
      blobs.each(&:purge_later)
      return render json: { status: 'running' }, status: :conflict
    end

    render json: { status: Conversations::AiDraft.status(@conversation.id) }, status: :accepted
  end

  def revise
    draft = Conversations::AiDraftNote.find(@conversation, params.require(:note_id))
    version = params.require(:version)
    feedback = params.require(:feedback).to_s.strip
    return head :unprocessable_entity if feedback.blank? || feedback.length > 2000

    draft.validate_version!(version)
    job = Conversations::AiDraft.enqueue(
      @conversation.id, Current.user.id, { 'note_id' => draft.note.id, 'version' => version, 'feedback' => feedback }
    )
    return render json: { status: 'running' }, status: :conflict unless job

    render json: { status: Conversations::AiDraft.status(@conversation.id) }, status: :accepted
  rescue Conversations::AiDraftNote::Conflict
    render json: { status: 'stale' }, status: :conflict
  end

  def send_reply
    return head :forbidden unless Current.user.id == Conversations::AiDraftNote::OWNER_ID
    return head :bad_request unless params[:confirmed] == true

    draft = Conversations::AiDraftNote.find(@conversation, params.require(:note_id))
    if Conversations::AiDraft.status(@conversation.id) == 'running'
      raise Conversations::AiDraftNote::Conflict, 'A draft revision is still running.'
    end

    render json: draft.send_reply!(params.require(:version)), status: :accepted
  rescue Conversations::AiDraftNote::Conflict => e
    render json: { error: e.message }, status: :conflict
  end

  private

  # Checked before the agent starts, so a file this inbox can't send doesn't cost a whole run.
  def acceptable_files?(files)
    return false unless files.all?(ActionDispatch::Http::UploadedFile) && files.size <= Conversations::AiDraft::MAX_FILES
    return false if files.any? { |file| file.size.zero? } || files.sum(&:size) > Conversations::AiDraft::MAX_UPLOAD_BYTES

    message = Message.new(account: @conversation.account, inbox: @conversation.inbox, conversation: @conversation)
    files.all? do |file|
      attachment = Attachment.new(account: message.account, message: message, file: file)
      attachment.validate
      attachment.errors[:file].empty?
    end
  end

  def ensure_available
    head :not_found unless Current.user.is_a?(User) && Conversations::AiDraft.webhook_token(Current.account)
  end
end
