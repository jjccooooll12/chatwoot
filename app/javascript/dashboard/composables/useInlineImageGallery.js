// FRESHDESK-SKIN: images inside an email body or a note (inline previews) open in the
// same full-screen GalleryView as image attachments, on click or tap.
import { ref } from 'vue';

// Signature icons, tracking pixels and emoji stay out of it.
const MIN_SIZE_PX = 40;

export const zoomableImages = root =>
  Array.from(root?.querySelectorAll('img') || []).filter(img => {
    const w = img.naturalWidth || img.width;
    const h = img.naturalHeight || img.height;
    return img.src && w >= MIN_SIZE_PX && h >= MIN_SIZE_PX;
  });

export const useInlineImageGallery = ({ messageId, sender, createdAt }) => {
  const galleryAttachment = ref(null);
  const galleryList = ref([]);

  const toAttachment = (img, index) => {
    const path = (img.src.split('?')[0] || '').toLowerCase();
    return {
      // GalleryView keys images by message_id, so each inline image gets its own.
      message_id: `${messageId?.value}-inline-${index}`,
      file_type: 'image',
      data_url: img.src,
      extension: path.includes('.') ? path.split('.').pop() : 'png',
      sender: sender?.value,
      created_at: createdAt?.value,
    };
  };

  const onContentClick = event => {
    const img = event.target?.closest?.('img');
    if (!img) return;
    const root = event.currentTarget;
    const images = zoomableImages(root);
    const index = images.indexOf(img);
    if (index === -1) return;
    // An image wrapped in a link opens the viewer, not the link.
    event.preventDefault();
    event.stopPropagation();
    galleryList.value = images.map(toAttachment);
    galleryAttachment.value = galleryList.value[index];
  };

  const closeGallery = () => {
    galleryAttachment.value = null;
    galleryList.value = [];
  };

  return { galleryAttachment, galleryList, onContentClick, closeGallery };
};
