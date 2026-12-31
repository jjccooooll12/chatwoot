require 'rails_helper'

RSpec.describe 'Production uploads', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account) }
  let(:url) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/production_upload" }
  let(:upload) { instance_double(Conversations::ProductionUpload, check: { ok: true, token: 'abc' }, start!: true) }
  let(:payload) { { note_id: 7, attachment_id: 9, order: '261230004-01', denier: 50 } }

  before do
    create(:inbox_member, user: agent, inbox: conversation.inbox)
    allow(Conversations::ProductionUpload).to receive(:find).with(conversation, 7, 9).and_return(upload)
  end

  it 'checks the file and starts the approved upload' do
    post "#{url}/check", params: payload, headers: admin.create_new_auth_token, as: :json
    expect(response.parsed_body).to eq('ok' => true, 'token' => 'abc')
    expect(upload).not_to have_received(:start!)

    post url, params: payload.merge(token: 'abc'), headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:accepted)
    expect(upload).to have_received(:start!).with(admin, { 'order' => '261230004-01', 'denier' => 50 }, 'abc')
  end

  it 'shows why it cannot start' do
    allow(upload).to receive(:start!).and_raise(Conversations::ProductionUpload::Error, 'Already uploaded.')
    post url, params: payload.merge(token: 'abc'), headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body).to eq('error' => 'Already uploaded.')
  end

  it 'is for administrators only' do
    [url, "#{url}/check"].each do |path|
      post path, params: payload.merge(token: 'abc'), headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end
    expect(Conversations::ProductionUpload).not_to have_received(:find)
  end
end
