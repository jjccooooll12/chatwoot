<script setup>
import { computed, useTemplateRef, ref, onMounted, watch } from 'vue';
import { useWindowSize } from '@vueuse/core';
import { Letter } from 'vue-letter';
import { sanitizeTextForRender } from '@chatwoot/utils';
import { allowedCssProperties } from 'lettersanitizer';

import Icon from 'next/icon/Icon.vue';
import Avatar from 'next/avatar/Avatar.vue';
import { EmailQuoteExtractor } from 'dashboard/helper/emailQuoteExtractor.js';
import { fixUnreadableText } from 'dashboard/helper/emailReadableColors.js';
import FormattedContent from 'next/message/bubbles/Text/FormattedContent.vue';
import BaseBubble from 'next/message/bubbles/Base.vue';
import AttachmentChips from 'next/message/chips/AttachmentChips.vue';
import EmailMeta from './EmailMeta.vue';
import TranslationToggle from 'dashboard/components-next/message/TranslationToggle.vue';

import GalleryView from 'dashboard/components/widgets/conversation/components/GalleryView.vue';
import { useInlineImageGallery } from 'dashboard/composables/useInlineImageGallery';
import { useMessageContext } from '../../provider.js';
import { MESSAGE_TYPES } from 'next/message/constants.js';
import { useTranslations } from 'dashboard/composables/useTranslations';

const {
  content,
  contentAttributes,
  attachments,
  messageType,
  sender,
  forceEmailExpanded,
  id,
  createdAt,
} = useMessageContext();

// FRESHDESK-SKIN: click or tap an inline image to see it full-screen.
const { galleryAttachment, galleryList, onContentClick, closeGallery } =
  useInlineImageGallery({ messageId: id, sender, createdAt });
const { width: windowWidth } = useWindowSize();

const displayName = computed(
  () => sender.value?.name || contentAttributes.value?.email?.from?.[0] || ''
);
const senderThumbnail = computed(() => sender.value?.thumbnail);
const clampedAvatarSize = computed(() => {
  const width = windowWidth.value || 1440;
  return Math.min(24, Math.max(20, Math.round(width * 0.018)));
});

const isExpandable = ref(false);
const isExpanded = ref(false);
const showQuotedMessage = ref(false);
const renderOriginal = ref(false);
const contentContainer = useTemplateRef('contentContainer');

onMounted(() => {
  isExpandable.value = contentContainer.value?.scrollHeight > 400;
  if (forceEmailExpanded?.value) {
    isExpanded.value = true;
  }
});

watch(
  () => forceEmailExpanded?.value,
  value => {
    if (value) {
      isExpanded.value = true;
    }
  }
);

const isOutgoing = computed(() => messageType.value === MESSAGE_TYPES.OUTGOING);

const { hasTranslations, translationContent } =
  useTranslations(contentAttributes);

const originalEmailText = computed(() => {
  const text =
    contentAttributes?.value?.email?.textContent?.full ?? content.value;
  return sanitizeTextForRender(text);
});

const originalEmailHtml = computed(
  () =>
    contentAttributes?.value?.email?.htmlContent?.full ||
    originalEmailText.value
);

const hasEmailContent = computed(() => {
  return (
    contentAttributes?.value?.email?.textContent?.full ||
    contentAttributes?.value?.email?.htmlContent?.full
  );
});

const messageContent = computed(() => {
  // If translations exist and we're showing translations (not original)
  if (hasTranslations.value && !renderOriginal.value) {
    return translationContent.value;
  }
  // Otherwise show original content
  return content.value;
});

const textToShow = computed(() => {
  // If translations exist and we're showing translations (not original)
  if (hasTranslations.value && !renderOriginal.value) {
    return translationContent.value;
  }
  // Otherwise show original text
  return originalEmailText.value;
});

const fullHTML = computed(() => {
  // If translations exist and we're showing translations (not original)
  if (hasTranslations.value && !renderOriginal.value) {
    return translationContent.value;
  }
  // Otherwise show original HTML
  return originalEmailHtml.value;
});

const unquotedHTML = computed(() =>
  EmailQuoteExtractor.extractQuotes(fullHTML.value)
);

const hasQuotedMessage = computed(() =>
  EmailQuoteExtractor.hasQuotes(fullHTML.value)
);

// Ensure unique keys for <Letter> when toggling between original and translated views.
// This forces Vue to re-render the component and update content correctly.
const translationKeySuffix = computed(() => {
  if (renderOriginal.value) return 'original';
  if (hasTranslations.value) return 'translated';
  return 'original';
});

// Agent replies were typed in our editor, so they keep its line spacing;
// customer emails keep their own client's formatting.
const letterClass = computed(
  () =>
    `prose prose-bubble !max-w-none letter-render ${isOutgoing.value ? 'prose-editor' : ''}`
);

// Pale text whose dark email background got dropped falls back to our text colour.
const fixEmailTextContrast = () => {
  const root = contentContainer.value;
  if (!root) return;
  fixUnreadableText(root, window.getComputedStyle(root).color);
};

onMounted(fixEmailTextContrast);
watch([fullHTML, unquotedHTML, showQuotedMessage], fixEmailTextContrast, {
  flush: 'post',
});

const handleSeeOriginal = () => {
  renderOriginal.value = !renderOriginal.value;
};
</script>

<template>
  <BaseBubble class="w-full" hide-meta data-bubble-name="email">
    <div class="flex w-full gap-3 pb-1">
      <Avatar
        :name="displayName"
        :src="senderThumbnail"
        :size="clampedAvatarSize"
        rounded-full
        class="shrink-0"
      />
      <div
        class="min-w-0 flex-1 text-fd-text"
        :class="
          isOutgoing
            ? 'rounded-lg bg-n-slate-2 pt-3.5 pb-6 pl-3.5 pr-[calc(0.875rem+var(--conv-gutter))] mr-[calc(var(--conv-gutter)*-1)]'
            : 'rounded-lg border border-fd-border bg-fd-surface px-3.5 pt-3.5 pb-1 shadow-sm'
        "
      >
        <EmailMeta class="mb-2" />
        <section ref="contentContainer" @click="onContentClick">
          <div
            :class="{
              'max-h-[400px] overflow-hidden relative':
                !isExpanded && isExpandable,
            }"
          >
            <div
              v-if="isExpandable && !isExpanded"
              class="absolute bottom-0 left-0 right-0 flex h-40 items-end bg-gradient-to-t from-fd-surface via-fd-surface via-20% to-transparent px-8"
            >
              <button
                class="text-n-slate-12 py-2 px-8 mx-auto text-center flex items-center gap-2"
                @click="isExpanded = true"
              >
                <Icon icon="i-lucide-maximize-2" />
                {{ $t('EMAIL_HEADER.EXPAND') }}
              </button>
            </div>
            <FormattedContent
              v-if="isOutgoing && content && !hasEmailContent"
              class="text-n-slate-12 prose-editor"
              :content="messageContent"
            />
            <template v-else>
              <Letter
                v-if="showQuotedMessage"
                :key="`letter-quoted-${translationKeySuffix}`"
                :class-name="letterClass"
                :allowed-css-properties="[
                  ...allowedCssProperties,
                  'transform',
                  'transform-origin',
                ]"
                :html="fullHTML"
                :text="textToShow"
              />
              <Letter
                v-else
                :key="`letter-unquoted-${translationKeySuffix}`"
                :class-name="letterClass"
                :html="unquotedHTML"
                :allowed-css-properties="[
                  ...allowedCssProperties,
                  'transform',
                  'transform-origin',
                ]"
                :text="textToShow"
              />
            </template>
            <!-- FRESHDESK-SKIN: the quoted history folds into a Gmail-style
                 "•••" pill; tapping it shows or hides the history. -->
            <button
              v-if="hasQuotedMessage"
              type="button"
              class="mt-2 inline-flex h-5 items-center rounded-full border border-fd-border bg-n-slate-2 px-2 text-fd-muted hover:bg-n-slate-3 hover:text-fd-text max-md:h-8 max-md:px-3"
              :class="{ 'bg-n-slate-3 text-fd-text': showQuotedMessage }"
              :title="
                showQuotedMessage
                  ? $t('CHAT_LIST.HIDE_QUOTED_TEXT')
                  : $t('CHAT_LIST.SHOW_QUOTED_TEXT')
              "
              :aria-label="
                showQuotedMessage
                  ? $t('CHAT_LIST.HIDE_QUOTED_TEXT')
                  : $t('CHAT_LIST.SHOW_QUOTED_TEXT')
              "
              :aria-expanded="showQuotedMessage"
              @click="showQuotedMessage = !showQuotedMessage"
            >
              <Icon icon="i-lucide-ellipsis" class="size-4" />
            </button>
          </div>
        </section>
        <TranslationToggle
          v-if="hasTranslations"
          class="py-2 px-3"
          :showing-original="renderOriginal"
          @toggle="handleSeeOriginal"
        />
        <section
          v-if="Array.isArray(attachments) && attachments.length"
          class="mt-2 space-y-2"
        >
          <AttachmentChips :attachments="attachments" class="gap-1" />
        </section>
      </div>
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

<style lang="scss">
// Tailwind resets break the rendering of google drive link in Gmail messages
// This fixes it using https://developer.mozilla.org/en-US/docs/Web/CSS/Attribute_selectors

.letter-render [class*='gmail_drive_chip'] {
  box-sizing: initial;
  @apply bg-n-slate-4 border-n-slate-6 rounded-md !important;

  a {
    @apply text-n-slate-12 !important;

    img {
      display: inline-block;
    }
  }
}

// Email clients (Gmail, Outlook) hardcode dir="ltr" on wrapper elements.
// In RTL apps this forces email content LTR regardless of actual text.
[dir='rtl'] .letter-render [dir='ltr'] {
  direction: inherit;
}
</style>

<style scoped>
/* FRESHDESK-SKIN: inline images open full-screen on click or tap. */
:deep(img) {
  cursor: zoom-in;
}
</style>
