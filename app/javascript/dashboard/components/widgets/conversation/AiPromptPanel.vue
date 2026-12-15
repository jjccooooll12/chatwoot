<script setup>
import {
  computed,
  inject,
  nextTick,
  onBeforeUnmount,
  onMounted,
  ref,
} from 'vue';
import { useI18n } from 'vue-i18n';
import { conversationAiDraft } from 'dashboard/composables/useConversationAiDraft';
import { useAlert } from 'dashboard/composables';
import AttachmentsPreview from 'dashboard/components/widgets/AttachmentsPreview.vue';
import Button from 'dashboard/components-next/button/Button.vue';

// The same limits as Conversations::AiDraft on the server.
const MAX_FILES = 10;
const MAX_BYTES = 20 * 1024 * 1024;

const emit = defineEmits(['close']);

const { t } = useI18n();
const { aiDraftRunning, promptAiAgent } = inject(conversationAiDraft, {});
const prompt = ref('');
const textarea = ref(null);
const form = ref(null);
const fileInput = ref(null);
const attachments = ref([]);
const isDragging = ref(false);
const canRun = computed(() => prompt.value.trim() && !aiDraftRunning?.value);
const label = key => t(`CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.${key}`);

const showButtons = () => form.value?.scrollIntoView({ block: 'end' });

onMounted(() => {
  textarea.value?.focus({ preventScroll: true });
  showButtons();
});

const release = items =>
  items.forEach(({ thumb }) => URL.revokeObjectURL(thumb));

onBeforeUnmount(() => release(attachments.value));

function addFiles(fileList) {
  const files = Array.from(fileList || []).filter(file => file.size > 0);
  if (!files.length || aiDraftRunning?.value) return;

  const all = [...attachments.value.map(item => item.resource), ...files];
  const bytes = all.reduce((total, file) => total + file.size, 0);
  if (all.length > MAX_FILES || bytes > MAX_BYTES) {
    useAlert(label('PROMPT_FILES_LIMIT'));
    return;
  }
  attachments.value = [
    ...attachments.value,
    ...files.map(file => ({
      id: crypto.randomUUID(),
      resource: file,
      thumb: URL.createObjectURL(file),
    })),
  ];
  nextTick(showButtons);
}

function keepAttachments(kept) {
  release(attachments.value.filter(item => !kept.includes(item)));
  attachments.value = kept;
}

function onPick(event) {
  addFiles(event.target.files);
  // Picking the same file again must still count as a change.
  event.target.value = '';
}

function onPaste(event) {
  if (!event.clipboardData?.files.length) return;
  event.preventDefault();
  addFiles(event.clipboardData.files);
}

function onDragLeave(event) {
  if (!form.value?.contains(event.relatedTarget)) isDragging.value = false;
}

function onDrop(event) {
  isDragging.value = false;
  addFiles(event.dataTransfer?.files);
}

async function run() {
  if (!canRun.value) return;
  // The text stays in the box when the request could not be started.
  const files = attachments.value.map(item => item.resource);
  if (await promptAiAgent(prompt.value.trim(), files)) emit('close');
}
</script>

<template>
  <form
    ref="form"
    class="relative flex flex-col gap-2 rounded-lg border border-fd-border bg-fd-surface p-3 shadow-sm"
    @submit.prevent="run"
    @keydown.esc.stop="emit('close')"
    @paste.stop="onPaste"
    @dragenter.prevent.stop="isDragging = true"
    @dragover.prevent.stop
    @dragleave.stop="onDragLeave"
    @drop.prevent.stop="onDrop"
  >
    <div
      v-if="isDragging"
      class="pointer-events-none absolute inset-0 z-10 grid place-content-center rounded-lg border-2 border-dashed border-n-brand bg-n-solid-1/90 text-sm font-medium text-n-blue-11"
    >
      {{ label('PROMPT_DROP') }}
    </div>
    <label for="ai-agent-prompt" class="text-sm font-medium">
      {{ label('PROMPT_LABEL') }}
    </label>
    <textarea
      id="ai-agent-prompt"
      ref="textarea"
      v-model="prompt"
      class="!mb-0 w-full resize-y rounded-md border-n-weak bg-n-solid-1 text-base text-n-slate-12 md:text-sm"
      rows="4"
      maxlength="5000"
      :placeholder="label('PROMPT_PLACEHOLDER')"
      :disabled="aiDraftRunning"
      @keydown.stop
      @keydown.esc="emit('close')"
      @keydown.enter.ctrl.prevent="run"
      @keydown.enter.meta.prevent="run"
    />
    <AttachmentsPreview
      v-if="attachments.length"
      :attachments="attachments"
      @remove-attachment="keepAttachments"
    />
    <p class="!mb-0 text-xs text-fd-muted">
      {{ label(attachments.length ? 'PROMPT_FILES_HINT' : 'PROMPT_HINT') }}
    </p>
    <input
      ref="fileInput"
      type="file"
      multiple
      class="hidden"
      @change="onPick"
    />
    <div class="flex flex-wrap gap-2">
      <Button
        type="submit"
        size="sm"
        icon="i-lucide-bot-message-square"
        :label="label(aiDraftRunning ? 'RUNNING' : 'PROMPT_RUN')"
        :disabled="!canRun"
      />
      <Button
        type="button"
        size="sm"
        variant="faded"
        color="slate"
        icon="i-lucide-paperclip"
        :label="label('PROMPT_ATTACH')"
        :disabled="aiDraftRunning"
        @click="fileInput?.click()"
      />
      <Button
        type="button"
        size="sm"
        variant="faded"
        color="slate"
        :label="label('PROMPT_CANCEL')"
        @click="emit('close')"
      />
    </div>
  </form>
</template>
