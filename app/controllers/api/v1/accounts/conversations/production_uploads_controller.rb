# Moves an order into production, so administrators only.
class Api::V1::Accounts::Conversations::ProductionUploadsController < Api::V1::Accounts::Conversations::BaseController
  before_action :check_admin_authorization?
  before_action :set_upload

  rescue_from Conversations::ProductionUpload::Error do |error|
    render json: { error: error.message }, status: :unprocessable_entity
  end

  # What would be stored on the order. Changes nothing.
  def check
    render json: @upload.check(options)
  end

  def create
    @upload.start!(Current.user, options, params.require(:token).to_s)
    head :accepted
  end

  private

  def set_upload
    @upload = Conversations::ProductionUpload.find(@conversation, params.require(:note_id), params.require(:attachment_id))
  end

  def options
    params.permit(:order, :denier).to_h
  end
end
