import { MESSAGE_TYPE } from 'shared/constants/messages';

const lastIncomingId = chat =>
  Math.max(
    0,
    ...(chat?.messages || [])
      .filter(message => message.message_type === MESSAGE_TYPE.INCOMING)
      .map(message => message.id)
  );

// FRESHDESK-SKIN: once we have replied we are waiting for the customer, so an
// open ticket moves to Pending. Call this before sending and the function it
// returns after the reply went out. A customer message that arrives in between
// keeps the ticket open: nobody has answered that one yet.
export const preparePendingAfterReply = (store, conversationId) => {
  const getChat = () => store.getters.getConversationById(conversationId);
  const answeredUpTo = lastIncomingId(getChat());

  return () => {
    const chat = getChat();
    if (chat?.status !== 'open' || lastIncomingId(chat) > answeredUpTo) return;
    store.dispatch('toggleStatus', { conversationId, status: 'pending' });
  };
};
