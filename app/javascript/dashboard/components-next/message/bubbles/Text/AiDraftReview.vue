<script setup>
import { computed, inject, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import ConversationApi from 'dashboard/api/conversations';
import { conversationAiDraft } from 'dashboard/composables/useConversationAiDraft';
import { emitter } from 'shared/helpers/mitt';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useMessageContext } from '../../provider';

const props = defineProps({
  review: { type: Object, default: undefined },
});

const { t } = useI18n();
const { id, conversationId, currentUserId, content, attachments } =
  useMessageContext();
const { aiDraftRunning, reviseAiDraft } = inject(conversationAiDraft, {});
const feedback = ref('');
const dialog = ref(null);
const approvedVersion = ref(null);
const sending = ref(false);
const localDelivery = ref(null);
const error = ref('');

const version = computed(() => props.review?.version || 'legacy');
const delivery = computed(() => props.review?.delivery || localDelivery.value);
const isBusy = computed(() => aiDraftRunning?.value || sending.value);
const hasFeedback = computed(() => feedback.value.trim().length > 0);
const canSend = computed(() => currentUserId.value === 1);
const statusKey = computed(
  () =>
    ({
      queued: 'QUEUED',
      sent: 'SENT',
      failed: 'FAILED_DELIVERY',
      unconfirmed: 'UNCONFIRMED',
    })[delivery.value?.status]
);
const label = key => t(`CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.${key}`);

watch(version, () => {
  feedback.value = '';
  error.value = '';
});

function revise() {
  if (!hasFeedback.value || isBusy.value || delivery.value) return;
  error.value = '';
  reviseAiDraft(id.value, version.value, feedback.value.trim());
}

function copyToReply() {
  emitter.emit('freshdesk:use-ai-draft', {
    content: content.value,
    attachments: attachments.value || [],
  });
}

function confirmSend() {
  approvedVersion.value = version.value;
  error.value = '';
  dialog.value?.open();
}

async function send() {
  if (isBusy.value || delivery.value || approvedVersion.value !== version.value)
    return;

  sending.value = true;
  try {
    const { data } = await ConversationApi.sendAiDraft(
      conversationId.value,
      id.value,
      approvedVersion.value
    );
    localDelivery.value = data;
    dialog.value?.close();
  } catch (requestError) {
    error.value = requestError.response?.data?.error || label('SEND_FAILED');
    dialog.value?.close();
  } finally {
    sending.value = false;
  }
}
</script>

<template>
  <div
    v-if="reviseAiDraft"
    class="flex flex-col gap-2 border-t border-n-weak pt-3"
  >
    <p v-if="statusKey" class="text-sm" role="status">
      {{ label(statusKey) }}
    </p>
    <template v-else>
      <label :for="`ai-draft-feedback-${id}`" class="text-sm font-medium">
        {{ label('FEEDBACK') }}
      </label>
      <textarea
        :id="`ai-draft-feedback-${id}`"
        v-model="feedback"
        class="w-full resize-y rounded-md border-n-weak bg-n-solid-1 text-sm text-n-slate-12"
        rows="2"
        maxlength="2000"
        :disabled="isBusy"
      />
      <div class="flex flex-wrap gap-2">
        <Button
          size="sm"
          variant="faded"
          icon="i-lucide-sparkles"
          :label="label('REVISE')"
          :disabled="!hasFeedback || isBusy"
          @click="revise"
        />
        <Button
          v-if="canSend"
          size="sm"
          icon="i-lucide-send"
          :label="label('SEND')"
          :disabled="hasFeedback || isBusy"
          @click="confirmSend"
        />
        <Button
          v-if="review"
          size="sm"
          variant="faded"
          color="slate"
          icon="i-lucide-pencil-line"
          :label="label('COPY_TO_REPLY')"
          :disabled="isBusy"
          @click="copyToReply"
        />
      </div>
      <p v-if="error" class="text-sm text-n-ruby-11" role="alert">
        {{ error }}
      </p>
      <Dialog
        v-if="canSend"
        ref="dialog"
        type="alert"
        width="sm"
        :title="label('CONFIRM_SEND')"
        :description="label('CONFIRM_DESCRIPTION')"
        :confirm-button-label="label('SEND')"
        :is-loading="sending"
        :disable-confirm-button="isBusy || approvedVersion !== version"
        @confirm="send"
      />
    </template>
  </div>
</template>
