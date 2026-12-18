import { ref } from 'vue';
import { useInlineImageGallery } from '../useInlineImageGallery';

const makeImg = (src, size = 400) => {
  const img = document.createElement('img');
  img.src = src;
  Object.defineProperty(img, 'naturalWidth', { value: size });
  Object.defineProperty(img, 'naturalHeight', { value: size });
  return img;
};

const click = (root, target) => {
  const event = new MouseEvent('click', { bubbles: true, cancelable: true });
  let captured;
  root.addEventListener('click', e => {
    captured = e;
  });
  target.dispatchEvent(event);
  return captured;
};

describe('useInlineImageGallery', () => {
  const setup = () =>
    useInlineImageGallery({
      messageId: ref(7),
      sender: ref({ name: 'Libero' }),
      createdAt: ref(1),
    });

  it('opens the clicked inline image with every image of the message', () => {
    const root = document.createElement('div');
    const a = makeImg('https://x.test/a.png');
    const link = document.createElement('a');
    link.href = 'https://x.test/b';
    const b = makeImg('https://x.test/b.jpg?x=1');
    link.appendChild(b);
    root.append(a, link, makeImg('https://x.test/pixel.gif', 1));
    const { galleryAttachment, galleryList, onContentClick, closeGallery } = setup();
    root.addEventListener('click', onContentClick);

    const event = click(root, b);

    expect(event.defaultPrevented).toBe(true);
    expect(galleryList.value).toHaveLength(2);
    expect(galleryAttachment.value).toMatchObject({
      message_id: '7-inline-1',
      file_type: 'image',
      data_url: 'https://x.test/b.jpg?x=1',
      extension: 'jpg',
    });
    closeGallery();
    expect(galleryAttachment.value).toBeNull();
  });

  it('ignores clicks that are not on an image, and tiny images', () => {
    const root = document.createElement('div');
    const p = document.createElement('p');
    const pixel = makeImg('https://x.test/pixel.gif', 1);
    root.append(p, pixel);
    const { galleryAttachment, onContentClick } = setup();
    root.addEventListener('click', onContentClick);
    click(root, p);
    click(root, pixel);
    expect(galleryAttachment.value).toBeNull();
  });
});
