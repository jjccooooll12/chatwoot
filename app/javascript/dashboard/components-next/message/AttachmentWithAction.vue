<script setup>
import { computed, inject } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'next/button/Button.vue';
import { ConversationAttachmentComposer, useMessageContext } from './provider';
import { MESSAGE_STATUS } from './constants';

const props = defineProps({
  attachment: { type: Object, default: null },
});

const { t } = useI18n();
const { conversationId, status } = useMessageContext();
const composer = inject(ConversationAttachmentComposer, null);

const canAttach = computed(
  () =>
    props.attachment?.filename &&
    status.value !== MESSAGE_STATUS.PROGRESS &&
    status.value !== MESSAGE_STATUS.FAILED &&
    composer?.canAttach(conversationId.value)
);

const isAttached = computed(
  () => canAttach.value && composer.isAttached(props.attachment.id)
);

const label = computed(() =>
  isAttached.value
    ? t('CONVERSATION.ATTACHMENT_ADDED_TO_RESPONSE')
    : t('CONVERSATION.ATTACH_TO_CURRENT_RESPONSE')
);
</script>

<template>
  <div
    v-tooltip="canAttach ? label : null"
    :class="
      canAttach ? 'group/attachment flex min-w-0 items-start gap-1' : 'contents'
    "
  >
    <slot />
    <Button
      v-if="canAttach"
      type="button"
      xs
      slate
      solid
      class="mt-1 shrink-0 opacity-0 focus-visible:opacity-100 group-hover/attachment:opacity-100 [@media(hover:none)]:opacity-100"
      :icon="isAttached ? 'i-lucide-check' : 'i-lucide-paperclip'"
      :aria-label="label"
      :aria-disabled="isAttached"
      @mousedown.prevent
      @click.stop="composer.attach(attachment, conversationId)"
    />
  </div>
</template>
