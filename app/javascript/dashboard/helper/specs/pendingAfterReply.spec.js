import { preparePendingAfterReply } from '../pendingAfterReply';

describe('preparePendingAfterReply', () => {
  let chat;
  let store;

  beforeEach(() => {
    chat = { id: 7, status: 'open', messages: [{ id: 1, message_type: 0 }] };
    store = {
      getters: { getConversationById: id => (id === 7 ? chat : undefined) },
      dispatch: vi.fn(),
    };
  });

  it('moves an open ticket to pending after our reply', () => {
    const finish = preparePendingAfterReply(store, 7);
    expect(store.dispatch).not.toHaveBeenCalled();
    chat.messages.push({ id: 2, message_type: 1 });
    finish();
    expect(store.dispatch).toHaveBeenCalledExactlyOnceWith('toggleStatus', {
      conversationId: 7,
      status: 'pending',
    });
  });

  it.each(['pending', 'resolved', 'snoozed'])('leaves a %s ticket', status => {
    chat.status = status;
    preparePendingAfterReply(store, 7)();
    expect(store.dispatch).not.toHaveBeenCalled();
  });

  it('stays open when the customer wrote while the reply was sending', () => {
    const finish = preparePendingAfterReply(store, 7);
    chat.messages.push({ id: 2, message_type: 0 });
    finish();
    expect(store.dispatch).not.toHaveBeenCalled();
  });
});
