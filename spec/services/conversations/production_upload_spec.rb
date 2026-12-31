require 'rails_helper'

RSpec.describe Conversations::ProductionUpload do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator, name: 'Ana') }
  let(:conversation) { create(:conversation, account: account, custom_attributes: { magento_order_increment_id: '261230009' }) }
  let(:worker) { 'http://172.18.0.1:8790/production' }
  let(:specs) { { 'order' => '261230004-01', 'folds' => %w[left right], 'denier' => 50 } }
  let(:note) { production_note('PRODUCTION FILE 261230005-01 (raw, 300 DPI)', 'label.png', files: [{ name: 'label.png', specs: specs }]) }
  let(:upload) { described_class.find(conversation, note.id, note.attachments.first.id) }

  before { create(:webhook, account: account, url: 'https://support.example.com/chat-agent-hook/token1') }

  def production_note(content, filename, production = nil)
    blob = ActiveStorage::Blob.create_and_upload!(io: Rails.root.join('spec/assets/avatar.png').open, filename: filename, content_type: 'image/png')
    params = { content: content, private: true, message_type: 'outgoing' }
    params[:content_attributes] = { described_class::KEY => production } if production
    Messages::MessageBuilder.new(admin, conversation, params).perform(reused_attachments: [blob])
  end

  def stub_worker(result)
    stub_request(:post, worker).with(headers: { 'X-Chat-Agent-Token' => 'token1' }).to_return(body: result.to_json)
  end

  def saved_upload
    note.reload.content_attributes[described_class::KEY]['uploads'].first
  end

  it 'sends the file with the specs of its note, and the denier chosen in the dialog' do
    stub_worker(ok: true, token: 'abc')

    expect(upload.check({ 'denier' => 75 })).to include('token' => 'abc')
    expect(WebMock).to(have_requested(:post, worker).with do |request|
      body = JSON.parse(request.body)
      expect(body).to include('apply' => false, 'order' => '261230004-01', 'name' => 'label.png',
                              'specs' => { 'folds' => %w[left right], 'denier' => 75 })
      expect(Base64.strict_decode64(body['png'])).to eq(Rails.root.join('spec/assets/avatar.png').binread)
    end)
  end

  it 'finds the order of an older note: typed, file name, title, ticket' do
    stub_worker(ok: true)
    { ['PRODUCTION FILE (raw)', '261230006-02_50x20mm.png', {}] => '261230006-02',
      ['**PRODUCTION FILE 261230005-01 (raw)**', 'label.png', {}] => '261230005-01',
      ['PRODUCTION FILE (raw)', 'brand.png', {}] => '261230009',
      ['PRODUCTION FILE (raw)', '261230006-02_x.png', { 'order' => '261230001-03' }] => '261230001-03' }.each do |(title, name, options), order|
      older = production_note(title, name)
      described_class.find(conversation, older.id, older.attachments.first.id).check(options)
      expect(WebMock).to(have_requested(:post, worker).with { |request| JSON.parse(request.body)['order'] == order })
    end
  end

  it 'only takes the files of a production note' do
    other = production_note('Points to check', 'preview.png')
    expect { described_class.find(conversation, other.id, other.attachments.first.id) }.to raise_error(ActiveRecord::RecordNotFound)

    unlisted = production_note('PRODUCTION FILE', 'preview.png', files: [{ name: 'label.png' }])
    expect { described_class.find(conversation, unlisted.id, unlisted.attachments.first.id) }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'uploads what was checked and keeps the result on the note' do
    upload.start!(admin, { 'denier' => 50 }, 'abc')
    expect(Conversations::ProductionUploadJob).to have_been_enqueued.with(note.id, note.attachments.first.id, admin.id, { 'denier' => 50 }, 'abc')
    expect(saved_upload).to include('status' => 'running', 'user' => 'Ana')
    expect { upload.start!(admin, {}, 'abc') }.to raise_error(described_class::Error, /already being uploaded/)

    stub_worker(ok: true, applied: true, order: '261230004-01', version: 3, state: '2A', warnings: [], error: nil)
    Conversations::ProductionUploadJob.perform_now(note.id, note.attachments.first.id, admin.id, { 'denier' => 50 }, 'abc')

    expect(WebMock).to(have_requested(:post, worker).with do |request|
      JSON.parse(request.body).slice('apply', 'expected', 'user') == { 'apply' => true, 'expected' => 'abc', 'user' => 'Ana' }
    end)
    expect(saved_upload).to include('status' => 'done', 'version' => 3, 'state' => '2A')
    expect(note.content_attributes[described_class::KEY]['files'].first['specs']).to eq(specs)
    expect { described_class.find(conversation, note.id, note.attachments.first.id).start!(admin, {}, 'abc') }
      .to raise_error(described_class::Error, /already on its order/)
  end

  it 'reports why an upload was refused and can be started again' do
    stub_worker(ok: false, applied: false, error: 'Order 261230004-01 is at 2B.')
    upload.perform(admin, {}, 'abc')
    expect(saved_upload).to include('status' => 'failed', 'error' => 'Order 261230004-01 is at 2B.')

    stub_request(:post, worker).to_timeout
    upload.perform(admin, {}, 'abc')
    expect(saved_upload).to include('status' => 'failed', 'error' => described_class::UNKNOWN_RESULT)
    expect { upload.check({}) }.to raise_error(described_class::Error, described_class::UNREACHABLE)
    expect { upload.start!(admin, {}, 'abc') }.to have_enqueued_job(Conversations::ProductionUploadJob)
  end

  it 'comes back after a run that never reported' do
    upload.start!(admin, {}, 'abc')
    travel_to(6.minutes.from_now) { expect { upload.start!(admin, {}, 'abc') }.not_to raise_error }
  end
end
