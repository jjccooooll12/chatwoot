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

    job = Conversations::AiDraft.enqueue(@conversation.id, Current.user.id, { 'prompt' => text })
    return render json: { status: 'running' }, status: :conflict unless job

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

  def ensure_available
    head :not_found unless Current.user.is_a?(User) && Conversations::AiDraft.webhook_token(Current.account)
  end
end
