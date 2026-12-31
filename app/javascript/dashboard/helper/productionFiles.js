const PRODUCTION_NOTE = /^\W*PRODUCTION FILE/;
// The server gives up on a run after this long (Conversations::ProductionUpload::STALE_AFTER).
const STALE_AFTER = 5 * 60;

const fileName = ({ dataUrl = '' }) => {
  const name = dataUrl.split('?')[0].split('/').pop();
  try {
    return decodeURIComponent(name);
  } catch {
    return name;
  }
};

/**
 * The PNG files of a PRODUCTION FILE note, each with the state of its upload.
 * @param {string} content - the note's text
 * @param {Array} attachments
 * @param {{files?: Array, uploads?: Array}} production - what the server stored on the note
 */
export const productionFiles = (content, attachments, production = {}) => {
  const listed = production.files?.map(({ name }) => name);
  if (!listed?.length && !PRODUCTION_NOTE.test(content || '')) return [];

  return (attachments || [])
    .map(attachment => ({ id: attachment.id, name: fileName(attachment) }))
    .filter(
      ({ name }) =>
        name.toLowerCase().endsWith('.png') &&
        (!listed?.length || listed.includes(name))
    )
    .map(file => {
      const upload = production.uploads?.find(
        ({ attachmentId }) => attachmentId === file.id
      );
      const stale =
        upload?.status === 'running' &&
        upload.at < Date.now() / 1000 - STALE_AFTER;
      return { ...file, upload: stale ? undefined : upload };
    });
};
