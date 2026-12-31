<script setup>
import { computed, ref } from 'vue';
import { useWindowSize } from '@vueuse/core';
import BaseBubble from 'next/message/bubbles/Base.vue';
import Avatar from 'next/avatar/Avatar.vue';
import FormattedContent from './FormattedContent.vue';
import AiDraftReview from './AiDraftReview.vue';
import ProductionUpload from './ProductionUpload.vue';
import { productionFiles } from 'dashboard/helper/productionFiles';
import AttachmentChips from 'next/message/chips/AttachmentChips.vue';
import TranslationToggle from 'dashboard/components-next/message/TranslationToggle.vue';
import PrivateNoteMeta from 'next/message/bubbles/PrivateNoteMeta.vue';
import { ATTACHMENT_TYPES, MESSAGE_TYPES } from '../../constants';
import GalleryView from 'dashboard/components/widgets/conversation/components/GalleryView.vue';
import { useInlineImageGallery } from 'dashboard/composables/useInlineImageGallery';
import { useMessageContext } from '../../provider.js';
import { useTranslations } from 'dashboard/composables/useTranslations';

const {
  content,
  attachments,
  contentAttributes,
  messageType,
  isPrivate,
  isEmailInbox,
  sender,
  id,
  createdAt,
} = useMessageContext();

// FRESHDESK-SKIN: click or tap an inline image to see it full-screen.
const { galleryAttachment, galleryList, onContentClick, closeGallery } =
  useInlineImageGallery({ messageId: id, sender, createdAt });

// A private note keeps whichever channel it was actually written under (its
// own inbox, not necessarily the conversation's current one — a conversation
// switched from chat to email keeps its old notes looking like chat notes).
// On an email note it gets its own Freshdesk-style header (sender + "added a
// private note" + time) and left-side avatar, matching the exact card layout
// regular email messages use (bubbles/Email/Index.vue) — only the background
// differs.
const review = computed(() => contentAttributes.value?.peachAiDraft);
const isAiDraft = computed(
  () =>
    isPrivate.value &&
    (review.value || content.value?.startsWith('**AI draft for review**\n\n'))
);

// The raw 300 DPI files of a PRODUCTION FILE note can go straight to their order.
const uploadableFiles = computed(() =>
  isPrivate.value
    ? productionFiles(
        content.value,
        attachments.value,
        contentAttributes.value?.peachProduction
      )
    : []
);

// A draft shows its pictures inside the text; only the files sent along with it get a chip.
const visibleAttachments = computed(() =>
  review.value
    ? attachments.value?.filter(
        ({ fileType }) => fileType === ATTACHMENT_TYPES.FILE
      )
    : attachments.value
);

const isPrivateEmailNote = computed(
  () => isPrivate.value && isEmailInbox.value
);

const senderThumbnail = computed(() => sender.value?.thumbnail);
const { width: windowWidth } = useWindowSize();
const clampedAvatarSize = computed(() => {
  const width = windowWidth.value || 1440;
  return Math.min(24, Math.max(20, Math.round(width * 0.018)));
});

const { hasTranslations, translationContent } =
  useTranslations(contentAttributes);

const renderOriginal = ref(false);

const renderContent = computed(() => {
  if (renderOriginal.value) {
    return content.value;
  }

  if (hasTranslations.value) {
    return translationContent.value;
  }

  return content.value;
});

const isTemplate = computed(() => {
  return messageType.value === MESSAGE_TYPES.TEMPLATE;
});

const isEmpty = computed(() => {
  return !content.value && !attachments.value?.length;
});

const handleSeeOriginal = () => {
  renderOriginal.value = !renderOriginal.value;
};
</script>

<template>
  <BaseBubble
    :class="isPrivateEmailNote ? 'w-full' : 'px-4 py-3'"
    :hide-meta="isPrivateEmailNote"
    data-bubble-name="text"
  >
    <!-- Same card layout as a regular email message (bubbles/Email/Index.vue)
    — left avatar flush at the edge on an unpainted row, background/rounding/
    padding live on the content column only (matching its outgoing/colored-
    card branch: pt-3.5 pb-6 px-3.5). Only the background color differs. -->
    <div v-if="isPrivateEmailNote" class="flex w-full gap-3 pb-1">
      <Avatar
        :name="sender?.name"
        :src="senderThumbnail"
        :size="clampedAvatarSize"
        rounded-full
        class="shrink-0"
      />
      <div
        class="min-w-0 flex-1 rounded-lg bg-[#feecd5] px-3.5 pb-6 pt-3.5 text-n-amber-12 dark:bg-[#302008]"
      >
        <PrivateNoteMeta class="mb-2" />
        <div class="gap-3 flex flex-col">
          <span v-if="isEmpty" class="text-n-slate-11">
            {{ $t('CONVERSATION.NO_CONTENT') }}
          </span>
          <FormattedContent
            v-if="renderContent"
            class="prose-editor [&_img]:cursor-zoom-in"
            :content="renderContent"
            @click="onContentClick"
          />
          <TranslationToggle
            v-if="hasTranslations"
            class="-mt-3"
            :showing-original="renderOriginal"
            @toggle="handleSeeOriginal"
          />
          <AttachmentChips :attachments="visibleAttachments" class="gap-2" />
          <AiDraftReview v-if="isAiDraft" :review="review" />
          <ProductionUpload
            v-if="uploadableFiles.length"
            :files="uploadableFiles"
          />
        </div>
      </div>
    </div>
    <div v-else class="gap-3 flex flex-col">
      <span v-if="isEmpty" class="text-n-slate-11">
        {{ $t('CONVERSATION.NO_CONTENT') }}
      </span>
      <FormattedContent
        v-if="renderContent"
        :content="renderContent"
        class="[&_img]:cursor-zoom-in"
        @click="onContentClick"
      />
      <TranslationToggle
        v-if="hasTranslations"
        class="-mt-3"
        :showing-original="renderOriginal"
        @toggle="handleSeeOriginal"
      />
      <AttachmentChips :attachments="visibleAttachments" class="gap-2" />
      <AiDraftReview v-if="isAiDraft" :review="review" />
      <ProductionUpload
        v-if="uploadableFiles.length"
        :files="uploadableFiles"
      />
      <template v-if="isTemplate">
        <div
          v-if="contentAttributes.submittedEmail"
          class="px-2 py-1 rounded-lg bg-n-alpha-3"
        >
          {{ contentAttributes.submittedEmail }}
        </div>
      </template>
    </div>
  </BaseBubble>
  <GalleryView
    v-if="galleryAttachment"
    show
    :attachment="galleryAttachment"
    :all-attachments="galleryList"
    @close="closeGallery"
    @update:show="closeGallery"
  />
</template>

<style>
p:last-child {
  margin-bottom: 0;
}
</style>
