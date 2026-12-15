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
    expect(Conversations::AiDraft).to have_received(:enqueue).with(conversation.id, admin.id, { 'prompt' => 'Ask the size' })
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
