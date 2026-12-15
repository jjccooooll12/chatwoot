require 'rails_helper'

RSpec.describe Conversations::AiDraftJob do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:conversation) { create(:conversation, account: account).reload }
  let(:notes) { conversation.messages.where(private: true).order(:id) }

  before do
    create(:webhook, account: account, url: 'https://support.example.com/chat-agent-hook/token1')
    create(:message, conversation: conversation, account: account, message_type: :incoming, content: 'Hello')
  end

  def run(request = nil)
    Redis::Alfred.set(Conversations::AiDraft.lock_key(conversation.id), 'token')
    described_class.perform_now(conversation.id, user.id, 'token', request)
    Conversations::AiDraft.status(conversation.id)
  end

  it 'logs every failure with its reason in one private note at the end of the ticket' do
    worker = stub_request(:post, Conversations::AiDraft::WORKER_URI.to_s)
    worker.to_return(status: 502, body: { error: 'No draft. Claude: usage limit reached.' }.to_json)
    expect(run).to eq('failed')
    expect(notes.count).to eq(1)
    expect(notes.last.content).to match(/\A\*\*AI agent: failed runs\*\*\n\n- \w+ \d+, \d\d:\d\d UTC, AI Draft: No draft\. Claude: usage limit reached\.\z/)

    create(:message, conversation: conversation, account: account, message_type: :incoming, content: 'More')
    worker.to_return(status: 502, body: '')
    run('prompt' => "Ask\nthe size")
    worker.to_timeout
    run('note_id' => 0, 'version' => 'x', 'feedback' => 'Shorter')

    expect(notes.reload.count).to eq(1)
    expect(notes.last.id).to eq(conversation.messages.maximum(:id))
    lines = notes.last.content.lines.grep(/\A- /)
    expect(lines.size).to eq(3)
    expect(lines.second).to include('Prompt (“Ask the size”): The agent server returned error 502.')
    expect(lines.third).to include('Redraft (“Shorter”)')
  end

  it 'explains an unreachable server' do
    stub_request(:post, Conversations::AiDraft::WORKER_URI.to_s).to_raise(Errno::ECONNREFUSED)
    run
    expect(notes.last.content).to include('The agent server could not be reached')
  end
end
