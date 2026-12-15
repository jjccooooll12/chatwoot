import { aiDraftReplyText } from '../aiDraftReply';

const note =
  '**DRAFT REPLY for review (not sent):**\n\nHi.\n\n\\\n![](https://x/y?cw_image_width=640px)\n\n\\\nKind regards,\\\nLibero';

describe('aiDraftReplyText', () => {
  it('drops the heading and keeps the pictures of an email', () => {
    expect(aiDraftReplyText(note)).toBe(note.split('**\n\n')[1]);
  });

  it('drops the sign-off when the reply box adds the signature', () => {
    expect(
      aiDraftReplyText(note, { signature: 'Kind regards,\r\n\r\nLibero' })
    ).toBe('Hi.\n\n\\\n![](https://x/y?cw_image_width=640px)');
  });

  it('drops the pictures for a chat', () => {
    expect(
      aiDraftReplyText('Hi.\n\n![](/rails/a)\n\nBye', { inlineImages: false })
    ).toBe('Hi.\n\nBye');
  });
});
