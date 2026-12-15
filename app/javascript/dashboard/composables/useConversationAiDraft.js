import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'vuex';
import ConversationApi from 'dashboard/api/conversations';
import { useAlert } from 'dashboard/composables';

const statusKeys = {
  ready: 'READY',
  answered: 'ANSWERED',
  empty: 'EMPTY',
  stale: 'STALE',
  // The agent itself failed: the server has logged why in a private note.
  failed: 'AGENT_FAILED',
  unreachable: 'FAILED',
  rejected: 'REJECTED',
};
const requestErrors = { 409: 'stale', 422: 'rejected' };

export const conversationAiDraft = Symbol('conversationAiDraft');

export function useConversationAiDraft() {
  const store = useStore();
  const { t } = useI18n();
  const conversationId = computed(() => store.getters.getSelectedChat?.id);
  const aiDraftAvailable = ref(false);
  const aiDraftRunning = ref(false);
  // Which button gets the spinner. After a page reload it is AI Draft.
  const startedByPrompt = ref(false);
  const aiPromptSpinning = computed(
    () => aiDraftRunning.value && startedByPrompt.value
  );
  const aiDraftSpinning = computed(
    () => aiDraftRunning.value && !startedByPrompt.value
  );
  let timer;
  let generation = 0;

  const alertStatus = status =>
    useAlert(t(`CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.${statusKeys[status]}`));

  const poll = async (id, currentGeneration, notify = false) => {
    try {
      const { data } = await ConversationApi.getAiDraft(id);
      if (generation !== currentGeneration) return;
      aiDraftAvailable.value = true;
      aiDraftRunning.value = data.status === 'running';
      if (aiDraftRunning.value) {
        timer = setTimeout(() => poll(id, currentGeneration, true), 2500);
      } else if (notify && statusKeys[data.status]) {
        alertStatus(data.status);
      }
    } catch {
      if (generation !== currentGeneration) return;
      aiDraftRunning.value = false;
      if (notify) alertStatus('unreachable');
    }
  };

  watch(
    conversationId,
    id => {
      generation += 1;
      clearTimeout(timer);
      // Keep the action visible for every open ticket. A transient status
      // request failure should not make the feature disappear from the UI.
      aiDraftAvailable.value = Boolean(id);
      aiDraftRunning.value = false;
      startedByPrompt.value = false;
      if (id) poll(id, generation);
    },
    { immediate: true }
  );

  onBeforeUnmount(() => {
    generation += 1;
    clearTimeout(timer);
  });

  async function requestDraft(sendRequest, byPrompt = false) {
    if (aiDraftRunning.value || !aiDraftAvailable.value) return false;
    const id = conversationId.value;
    const currentGeneration = generation;
    startedByPrompt.value = byPrompt;
    aiDraftRunning.value = true;
    try {
      await sendRequest(id);
      if (generation !== currentGeneration) return true;
      poll(id, currentGeneration, true);
      return true;
    } catch (error) {
      if (generation !== currentGeneration) return false;
      aiDraftRunning.value = false;
      alertStatus(requestErrors[error.response?.status] || 'unreachable');
      return false;
    }
  }

  const startAiDraft = () =>
    requestDraft(id => ConversationApi.startAiDraft(id));
  // Resolves to true once the agent has the prompt.
  const promptAiAgent = (prompt, files) =>
    requestDraft(id => ConversationApi.promptAiAgent(id, prompt, files), true);
  const reviseAiDraft = (noteId, version, feedback) =>
    requestDraft(id =>
      ConversationApi.reviseAiDraft(id, noteId, version, feedback)
    );

  return {
    aiDraftAvailable,
    aiDraftRunning,
    aiDraftSpinning,
    aiPromptSpinning,
    startAiDraft,
    promptAiAgent,
    reviseAiDraft,
  };
}
