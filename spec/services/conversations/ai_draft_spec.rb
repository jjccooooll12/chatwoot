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

  context 'when the draft is sent from its private note' do
    let(:draft_note) do
      described_class.new(conversation, user).perform
      Conversations::AiDraftNote.find(conversation, notes.first.id)
    end

    before do
      stub_worker(worker_result.merge(draft: 'Hi there', previews: [], production_files: []))
      stub_const('Conversations::AiDraftNote::OWNER_ID', user.id)
      stub_const('Conversations::AiDraftNote::WIDGET_SENDER_ID', user.id)
    end

    it 'moves an open website chat to pending at once' do
      draft_note.send_reply!(draft_note.review['version'])
      expect(conversation.reload).to be_pending
    end

    it 'leaves a closed website chat closed' do
      draft_note
      conversation.resolved!
      draft_note.send_reply!(draft_note.review['version'])
      expect(conversation.reload).to be_resolved
    end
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

  it 'keeps what the agent knows about a raw file on its note' do
    specs = { 'order' => '261230004-01', 'denier' => 50 }
    stub_worker(worker_result.merge(production_files: [{ filename: 'brand_50x20mm.png', data: encoded, specs: specs }]))
    described_class.new(conversation, user).perform

    expect(notes.last.content_attributes['peach_production']).to eq('files' => [{ 'name' => 'brand_50x20mm.png', 'specs' => specs }])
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

  it 'revises and sends a draft posted on an order ticket with no public messages, at its own picture width' do
    conversation.messages.destroy_all
    channel = create(:channel_email, account: account)
    conversation.update!(inbox: channel.inbox)
    stub_const('Conversations::AiDraftNote::OWNER_ID', user.id)
    posted = Conversations::AiDraftNote.new(conversation)
    posted.write!(user: user, public_id: 0, result: {
                    draft: "Hi Ana,\n\n[[PREVIEW1]]\n\nKind regards,\nLibero", keep_previews: false, preview_widths: { '1' => 360 }, points: [],
                    production_files: [], attachments: [], previews: [{ io: StringIO.new(png), filename: 'a.png', content_type: 'image/png' }]
                  })
    expect(posted.note.content).to include('cw_image_width=360px')

    stub_worker(worker_result.merge(previews: [], production_files: [], keep_previews: true, draft: "Hello Ana,\n\n[[PREVIEW1]]"))
    revision = { 'note_id' => posted.note.id, 'version' => posted.review['version'], 'feedback' => 'Say hello' }
    expect(described_class.new(conversation, user).perform(revision)).to eq('ready')

    draft = Conversations::AiDraftNote.pending(conversation)
    expect(draft.note.content).to include('Hello Ana', 'cw_image_width=360px')
    draft.send_reply!(draft.review['version'])
    expect(conversation.messages.where(private: false).last.content).to include('Hello Ana', 'cw_image_width=360px')
  end

  it 'puts no backslashes on a list right under its intro line, in the note and in the email' do
    conversation.update!(inbox: create(:channel_email, account: account).inbox)
    stub_const('Conversations::AiDraftNote::OWNER_ID', user.id)
    draft = "Hello Ana,\n\nOption A, per label:\n- 50 pieces: $72\n- 100 pieces: $120\nThese are totals.\n\nKind regards,\nLibero"
    stub_worker(worker_result.merge(draft: draft, previews: [], production_files: []))
    described_class.new(conversation, user).perform

    body = "Hello Ana,\n\n\\\nOption A, per label:\n\n- 50 pieces: $72\n- 100 pieces: $120\n\n\\\nThese are totals.\n\n\\\nKind regards,\\\nLibero"
    note = Conversations::AiDraftNote.pending(conversation)
    expect(note.note.content).to eq("#{Conversations::AiDraftNote::HEADING}\n\n#{body}")
    note.send_reply!(note.review['version'])
    sent = conversation.messages.where(private: false).last.content
    expect(sent).to eq(body)
    html = ChatwootMarkdownRenderer.new(sent).render_message
    expect(html).to include('<li>')
    expect(html).not_to include('\\')
  end

  it 'drops line break markers the agent typed itself' do
    conversation.update!(inbox: create(:channel_email, account: account).inbox)
    draft = "Hello Ana,\\\n\n\\\nHere is the answer. \\\\\n\nKind regards,\\\nLibero\\"
    stub_worker(worker_result.merge(draft: draft, previews: [], production_files: []))
    described_class.new(conversation, user).perform

    note = Conversations::AiDraftNote.pending(conversation)
    expect(note.review['draft']).not_to include('\\')
    expect(note.note.content).to end_with("Hello Ana,\n\n\\\nHere is the answer.\n\n\\\nKind regards,\\\nLibero")
  end

  it 'never shows a backslash, whatever kind of block the draft holds' do
    conversation.update!(inbox: create(:channel_email, account: account).inbox)
    ['1) One', '1. One', '- One', '+ One', '> Quoted', '# Title', '---', '```'].each do |line|
      draft = "Hello,\n\nAnswers:\n#{line}\n#{line}\n\n#{line}\n\nKind regards,\nLibero"
      stub_worker(worker_result.merge(draft: draft, previews: [], production_files: []))
      described_class.new(conversation, user).perform
      # Plain CommonMark, without the renderer's own guard.
      html = CommonMarker.render_html(conversation.messages.where(private: true).order(:id).to_a.reverse
                                                  .find { |message| message.content_attributes['peach_ai_draft'] }.content)
      expect(html).not_to include('\\'), "backslash next to #{line}"
    end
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

    it 'gives the uploaded files to the worker, keeps the chosen ones on the draft and sends them' do
      price_list, picture = %w[prices.pdf photo.png].map do |name|
        ActiveStorage::Blob.create_and_upload!(io: StringIO.new(png), filename: name)
      end
      stub_worker(worker_result.merge(attachments: [{ id: picture.id }, { filename: 'made.txt', data: Base64.strict_encode64('Hi') }]))
      blob_ids = [price_list.id, picture.id]
      expect(described_class.new(conversation, user).perform(request.merge('blob_ids' => blob_ids))).to eq('ready')

      expect(a_request(:post, described_class::WORKER_URI.to_s).with do |r|
        JSON.parse(r.body)['files'].map { |file| file.values_at('id', 'source', 'filename', 'data') } ==
          [[price_list.id, 'upload', 'prices.pdf', encoded], [picture.id, 'upload', 'photo.png', encoded]]
      end).to have_been_made
      draft = Conversations::AiDraftNote.pending(conversation)
      expect(draft.note.reload.attachments.map(&:file_type)).to contain_exactly('image', 'file', 'file')
      expect(draft.reply_files.map { |blob| blob.filename.to_s }).to eq(%w[photo.png made.txt])
      expect(draft.revision_context[:preview_count]).to eq(1)

      # A revision gets the files of the draft, and drops the ones the worker leaves out.
      stub_worker(worker_result.merge(previews: [], keep_previews: true, attachments: [{ id: picture.id }]))
      revision = { 'note_id' => draft.note.id, 'version' => draft.review['version'], 'feedback' => 'Only the photo' }
      expect(described_class.new(conversation, user).perform(revision)).to eq('ready')
      draft = Conversations::AiDraftNote.pending(conversation)
      expect(draft.reply_files).to eq([picture])
      expect(draft.revision_context[:preview_count]).to eq(1)

      create(:user, account: account, id: Conversations::AiDraftNote::WIDGET_SENDER_ID) unless User.exists?(5)
      draft.send_reply!(draft.review['version'])
      expect(conversation.messages.where(private: false).last.attachments.map { |a| a.file.filename.to_s }).to eq(%w[brand-1.png photo.png])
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
