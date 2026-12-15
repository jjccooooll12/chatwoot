# One private note per ticket that logs every failed run of the AI agent, newest last.
class Conversations::AiDraftFailureNote
  HEADING = '**AI agent: failed runs**'.freeze
  MAX_ENTRIES = 20
  REASONS = {
    'stale' => 'The conversation or the draft changed while the agent was working, so its text was not saved. Try again.',
    'empty' => 'There is no message to answer on this ticket yet. Use Prompt to say what you need.'
  }.freeze
  UNREACHABLE = [Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH, Net::OpenTimeout, SocketError, EOFError].freeze

  def self.reason_for(error)
    case error
    when Conversations::AiDraft::WorkerError then error.message
    when Net::ReadTimeout then 'The agent did not finish in time.'
    when *UNREACHABLE then "The agent server could not be reached (#{error.class})."
    else "Unexpected error in Chatwoot (#{error.class}: #{error.message.squish.truncate(300)})."
    end
  end

  def initialize(conversation, user)
    @conversation = conversation
    @user = user
  end

  def add!(request, reason)
    @conversation.with_lock do
      old = existing
      entries = old ? old.content.lines.map(&:chomp).select { |line| line.start_with?('- ') } : []
      content = "#{HEADING}\n\n#{(entries + [entry(request, reason)]).last(MAX_ENTRIES).join("\n")}"
      if old && old.id == @conversation.messages.maximum(:id)
        old.update!(content: content)
      else
        # The log moves to the end of the ticket, where the new failure is noticed.
        old&.destroy!
        Messages::MessageBuilder.new(@user, @conversation, content: content, private: true, message_type: 'outgoing').perform
      end
    end
  end

  private

  def existing
    @conversation.messages.where(private: true, message_type: :outgoing)
                 .where('content LIKE ?', "#{self.class.sanitize(HEADING)}%").order(:id).last
  end

  def entry(request, reason)
    asked = request && (request['prompt'] || request['feedback'])
    action = if request.nil?
               'AI Draft'
             else
               request.key?('prompt') ? 'Prompt' : 'Redraft'
             end
    action += " (“#{asked.squish.truncate(300)}”)" if asked.present?
    "- #{Time.current.utc.strftime('%b %-d, %H:%M UTC')}, #{action}: #{reason.squish}"
  end

  def self.sanitize(text)
    ActiveRecord::Base.sanitize_sql_like(text)
  end
end
