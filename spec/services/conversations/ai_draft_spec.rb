require 'rails_helper'

describe Conversations::AiDraft do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:conversation) { create(:conversation, account: account).reload }
  let(:png) { Rails.root.join('spec/assets/avatar.png').binread }
  let(:encoded) { Base64.strict_encode64(png) }
  let(:worker_result) do
    {
      draft: "Here is your label:\n\n[[PREVIEW1]]", review_points: ['Confirm the size'],
      previews: [{ filename: 'brand-1.png', data: encoded }],
      production_files: [{ filename: 'brand_50x20mm.png', data: encoded }]
    }
  end
  let(:notes) { conversation.messages.where(private: true).order(:id) }

  before do
    create(:webhook, account: account, url: 'https://support.example.com/chat-agent-hook/token1')
    create(:message, conversation: conversation, account: account, message_type: :incoming, content: 'Hello')
    stub_worker(worker_result)
  end

  def stub_worker(result)
    stub_request(:post, described_class::WORKER_URI.to_s).to_return(status: 200, body: result.to_json)
  end

  it 'saves the draft, the points and the raw files as separate private notes' do
    expect(described_class.new(conversation, user).perform).to eq('ready')

    draft, points, files = notes.to_a
    expect(draft.content).to start_with(Conversations::AiDraftNote::HEADING)
    expect(draft.attachments.count).to eq(1)
    expect(points.content).to include('- Confirm the size')
    expect(files.content).to eq(Conversations::AiDraftNote::FILES_HEADING)
    expect(files.attachments.first.file.filename.to_s).to eq('brand_50x20mm.png')
    expect(draft.content_attributes['peach_ai_draft']).to include('points_id' => points.id, 'files_id' => files.id)
  end

  it 'replaces the raw files on a revision and keeps the previews when asked to' do
    described_class.new(conversation, user).perform
    draft, points, files = notes.to_a
    stub_worker(worker_result.merge(previews: [], keep_previews: true, draft: "Here is the new label:\n\n[[PREVIEW1]]"))

    revision = { 'note_id' => draft.id, 'version' => draft.content_attributes['peach_ai_draft']['version'], 'feedback' => 'Say new' }
    expect(described_class.new(conversation, user).perform(revision)).to eq('ready')

    expect(notes.reload.ids).to include(draft.id, points.id)
    expect(notes.ids).not_to include(files.id)
    expect(notes.count).to eq(3)
    expect(draft.reload.content).to include('the new label')
    expect(draft.attachments.count).to eq(1)
    expect(a_request(:post, described_class::WORKER_URI.to_s).with { |r| JSON.parse(r.body).dig('revision', 'feedback') == 'Say new' })
      .to have_been_made
  end

  it 'keeps the current raw files when a revision has none' do
    described_class.new(conversation, user).perform
    draft, _points, files = notes.to_a
    stub_worker(worker_result.merge(production_files: []))

    revision = { 'note_id' => draft.id, 'version' => draft.content_attributes['peach_ai_draft']['version'], 'feedback' => 'Shorter' }
    described_class.new(conversation, user).perform(revision)

    expect(draft.reload.content_attributes['peach_ai_draft']['files_id']).to eq(files.id)
    expect(files.reload).to be_present
  end

  describe 'a prompt' do
    let(:request) { { 'prompt' => 'Ask which size they want' } }

    it 'writes a draft, also on a ticket with no public messages, and sends the prompt to the worker' do
      conversation.messages.destroy_all
      expect(described_class.new(conversation, user).perform(request)).to eq('ready')

      draft = notes.first
      expect(draft.content).to start_with(Conversations::AiDraftNote::HEADING)
      expect(Conversations::AiDraftNote.pending(conversation).note).to eq(draft)
      expect(a_request(:post, described_class::WORKER_URI.to_s).with { |r| JSON.parse(r.body)['prompt'] == { 'text' => request['prompt'] } })
        .to have_been_made
    end

    it 'replaces the draft waiting on the ticket and gives it to the worker' do
      described_class.new(conversation, user).perform
      first = notes.first
      stub_worker(worker_result.merge(draft: "Which size?\n\n[[PREVIEW1]]"))
      expect(described_class.new(conversation, user).perform(request)).to eq('ready')

      expect(notes.reload.count).to eq(3)
      expect(first.reload.content).to include('Which size?')
      expect(a_request(:post, described_class::WORKER_URI.to_s).with do |r|
        JSON.parse(r.body)['prompt']&.slice('draft', 'preview_count') == { 'draft' => worker_result[:draft], 'preview_count' => 1 }
      end).to have_been_made
    end

    it 'posts an answer when no customer reply is needed and leaves the waiting draft alone' do
      described_class.new(conversation, user).perform
      before = notes.pluck(:id, :content)
      stub_worker(answer: 'It ships from Utah.', review_points: ['Cart prepared'], previews: [], production_files: [])
      expect(described_class.new(conversation, user).perform(request)).to eq('answered')

      expect(notes.reload.pluck(:id, :content).first(3)).to eq(before)
      expect(notes.last.content).to eq("**Agent answer**\n\n> Ask which size they want\n\nIt ships from Utah.\n\n- Cart prepared")
      expect(Conversations::AiDraftNote.pending(conversation)).to be_present
    end
  end

  it 'does not save a draft when the customer wrote meanwhile' do
    stub_request(:post, described_class::WORKER_URI.to_s).to_return do
      create(:message, conversation: conversation, account: account, message_type: :incoming, content: 'One more thing')
      { status: 200, body: worker_result.to_json }
    end

    expect(described_class.new(conversation, user).perform).to eq('stale')
    expect(notes.count).to eq(0)
  end
end
