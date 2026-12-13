class Api::V1::Accounts::Conversations::AiDraftsController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_available

  def show
    render json: { status: Conversations::AiDraft.status(@conversation.id) }
  end

  def create
    Conversations::AiDraft.enqueue(@conversation.id, Current.user.id)
    render json: { status: Conversations::AiDraft.status(@conversation.id) }, status: :accepted
  end

  private

  def ensure_available
    head :not_found unless Current.user.is_a?(User) && Conversations::AiDraft.webhook_token(Current.account)
  end
end
