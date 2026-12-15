<script setup>
import { computed, inject, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { conversationAiDraft } from 'dashboard/composables/useConversationAiDraft';
import Button from 'dashboard/components-next/button/Button.vue';

const emit = defineEmits(['close']);

const { t } = useI18n();
const { aiDraftRunning, promptAiAgent } = inject(conversationAiDraft, {});
const prompt = ref('');
const textarea = ref(null);
const form = ref(null);
const canRun = computed(() => prompt.value.trim() && !aiDraftRunning?.value);
const label = key => t(`CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.${key}`);

onMounted(() => {
  textarea.value?.focus({ preventScroll: true });
  form.value?.scrollIntoView({ block: 'end' });
});

async function run() {
  if (!canRun.value) return;
  // The text stays in the box when the request could not be started.
  if (await promptAiAgent(prompt.value.trim())) emit('close');
}
</script>

<template>
  <form
    ref="form"
    class="flex flex-col gap-2 rounded-lg border border-fd-border bg-fd-surface p-3 shadow-sm"
    @submit.prevent="run"
    @keydown.esc.stop="emit('close')"
  >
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
    <p class="!mb-0 text-xs text-fd-muted">{{ label('PROMPT_HINT') }}</p>
    <div class="flex gap-2">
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
        :label="label('PROMPT_CANCEL')"
        @click="emit('close')"
      />
    </div>
  </form>
</template>
