const HEADING = /^\*\*DRAFT REPLY for review \([^)]*\):\*\*\s*/;
const IMAGE = /!\[[^\]]*\]\([^)]*\)/g;
const escapeRegExp = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

// The text of an AI draft note as it goes into the reply box.
// signature: the one the reply box adds by itself, so the draft's own sign-off is not shown twice.
// inlineImages: false for chats, where pictures are sent as files instead.
export const aiDraftReplyText = (
  noteContent,
  { signature = '', inlineImages = true } = {}
) => {
  let text = (noteContent || '').replace(HEADING, '');
  if (!inlineImages) {
    text = text.replace(IMAGE, '').replace(/\n{3,}/g, '\n\n');
  }

  const signatureLines = signature
    .split(/[\s\\]*\n[\s\\]*/)
    .map(line => line.trim())
    .filter(Boolean);
  if (signatureLines.length) {
    const signOff = signatureLines.map(escapeRegExp).join('[\\s\\\\]+');
    text = text.replace(new RegExp(`(^|[\\s\\\\]+)${signOff}[\\s\\\\]*$`), '');
  }
  return text.trim();
};
