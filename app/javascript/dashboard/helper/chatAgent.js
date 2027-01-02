import { MESSAGE_TYPE } from 'shared/constants/messages';

// Jeffrey C., the agent that answers website chats.
const CHAT_AGENT_USER_ID = 5;

// Same rule as the agent itself (chat_agent.py): it is out of a chat after Stop,
// and after a person replied, until Play.
export const isChatAgentStopped = chat => {
  const {
    chat_agent_stopped: stopped,
    chat_agent_resumed_after: resumedAfter = 0,
  } = chat.custom_attributes || {};
  if (stopped) return true;

  const replies = (chat.messages || []).filter(
    message =>
      message.message_type === MESSAGE_TYPE.OUTGOING && !message.private
  );
  const byAgent = message => message.sender?.id === CHAT_AGENT_USER_ID;
  const lastByAgent = Math.max(
    0,
    ...replies.filter(byAgent).map(message => message.id)
  );
  return replies.some(
    message =>
      !byAgent(message) && message.id > Math.max(lastByAgent, resumedAfter)
  );
};
