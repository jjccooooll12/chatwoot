require 'rails_helper'

RSpec.describe 'Conversation AI prompt', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:conversation) { create(:conversation, account: account) }
  let(:url) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/ai_draft/prompt" }

  before do
    create(:webhook, account: account, url: 'https://support.example.com/chat-agent-hook/token1')
    allow(Conversations::AiDraft).to receive(:enqueue).and_return(true)
  end

  it 'starts the agent with the prompt' do
    post url, params: { prompt: ' Ask the size ' }, headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:accepted)
    expect(Conversations::AiDraft).to have_received(:enqueue).with(conversation.id, admin.id, { 'prompt' => 'Ask the size', 'blob_ids' => [] })
  end

  it 'stores the uploaded files and passes them on' do
    files = [fixture_file_upload(Rails.root.join('spec/assets/avatar.png'), 'image/png')]
    post url, params: { prompt: 'Send this', files: files }, headers: admin.create_new_auth_token

    expect(response).to have_http_status(:accepted)
    blob = ActiveStorage::Blob.last
    expect(blob.filename.to_s).to eq('avatar.png')
    expect(blob.download).to eq(Rails.root.join('spec/assets/avatar.png').binread)
    expect(Conversations::AiDraft).to have_received(:enqueue)
      .with(conversation.id, admin.id, { 'prompt' => 'Send this', 'blob_ids' => [blob.id] })
  end

  it 'refuses too many files and files this inbox cannot send' do
    files = Array.new(11) { fixture_file_upload(Rails.root.join('spec/assets/avatar.png'), 'image/png') }
    post url, params: { prompt: 'Send', files: files }, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:unprocessable_entity)

    script = Rack::Test::UploadedFile.new(StringIO.new("MZ\x90"), 'application/x-msdownload', original_filename: 'a.exe')
    post url, params: { prompt: 'Send', files: [script] }, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:unprocessable_entity)
    expect(Conversations::AiDraft).not_to have_received(:enqueue)
  end

  it 'refuses an overlong prompt, a running agent and a signed-out request' do
    post url, params: { prompt: 'a' * 5001 }, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unprocessable_entity)

    allow(Conversations::AiDraft).to receive(:enqueue).and_return(nil)
    post url, params: { prompt: 'Ask' }, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:conflict)

    post url, params: { prompt: 'Ask' }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end
end
