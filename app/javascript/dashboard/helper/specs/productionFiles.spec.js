import { productionFiles } from '../productionFiles';

const attachment = (id, name) => ({
  id,
  dataUrl: `https://x.test/rails/active_storage/blobs/redirect/abc--1/${encodeURIComponent(name)}?a=1`,
});

describe('productionFiles', () => {
  it('takes the PNG files of a PRODUCTION FILE note', () => {
    const files = [attachment(1, 'my label.png'), attachment(2, 'label.pdf')];
    expect(productionFiles('**PRODUCTION FILE (raw)**', files)).toEqual([
      { id: 1, name: 'my label.png', upload: undefined },
    ]);
    expect(productionFiles('PRODUCTION FILES x', files)).toHaveLength(1);
    expect(productionFiles('Points about the PRODUCTION FILE', files)).toEqual(
      []
    );
    expect(productionFiles(null, null)).toEqual([]);
  });

  it('takes only the listed files, whatever the note says', () => {
    const files = [attachment(1, 'preview.png'), attachment(2, 'label.png')];
    const production = { files: [{ name: 'label.png', specs: {} }] };
    expect(
      productionFiles('Agent answer', files, production).map(({ id }) => id)
    ).toEqual([2]);
  });

  it('adds the state of the upload and forgets a run that never reported', () => {
    const files = [attachment(1, 'a.png'), attachment(2, 'b.png')];
    const now = Date.now() / 1000;
    const uploads = [
      { attachmentId: 1, status: 'running', at: now - 10 },
      { attachmentId: 2, status: 'running', at: now - 600 },
    ];
    const [first, second] = productionFiles('PRODUCTION FILE', files, {
      uploads,
    });
    expect(first.upload.status).toBe('running');
    expect(second.upload).toBeUndefined();
  });
});
