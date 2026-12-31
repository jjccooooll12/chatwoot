<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import ConversationApi from 'dashboard/api/conversations';
import { useAdmin } from 'dashboard/composables/useAdmin';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import { useMessageContext } from '../../provider';

defineProps({
  files: { type: Array, required: true },
});

const DENIERS = [50, 75, 100];

const { t } = useI18n();
const { isAdmin } = useAdmin();
const { id, conversationId } = useMessageContext();

const dialog = ref(null);
const file = ref(null);
const order = ref('');
const denier = ref(null);
const result = ref(null);
const checking = ref(false);
const starting = ref(false);
const startedIds = ref([]);
const error = ref('');
let latestCheck = 0;

const label = (key, values) =>
  t(`CHAT_LIST.FRESHDESK_DETAIL.PRODUCTION.${key}`, values || {});

const isRunning = ({ id: fileId, upload }) =>
  upload?.status === 'running' ||
  (!upload && startedIds.value.includes(fileId));

const orderChanged = computed(
  () => order.value.trim() !== (result.value?.order || '')
);
const canConfirm = computed(
  () => result.value?.ok && !orderChanged.value && !checking.value
);

const folds = computed(() => {
  const { folds: sides, edges, folds_in_artwork: inArtwork } = result.value;
  if (!sides.length) return edges === '-' ? label('FOLDS_NONE') : edges;
  return label(inArtwork ? 'FOLDS_IN_ARTWORK' : 'FOLDS_ADDED', {
    edges,
    sides: sides.join(' + '),
  });
});

const specs = computed(() => {
  if (!result.value?.ok) return [];
  const data = result.value;
  const folded = data.folds.length > 0;
  return [
    ['CUSTOMER', data.customer],
    ['VERSION', data.version],
    [folded ? 'SIZE' : 'SIZE_FLAT', data.size],
    folded && ['TOTAL', data.total],
    ['FOLDS', folds.value],
    [
      'THREAD',
      label(
        data.thread_type === 'double_white'
          ? 'THREAD_DOUBLE_WHITE'
          : 'THREAD_STANDARD'
      ),
    ],
    ['QUANTITY', data.quantity],
    ['APPLICATION', data.application],
    ['PHOTO_PROOF', data.photo_proof],
    data.comment && ['COMMENT', data.comment],
  ].filter(Boolean);
});

const payload = () => ({
  note_id: id.value,
  attachment_id: file.value.id,
  order: order.value.trim(),
  denier: denier.value,
});

async function check() {
  latestCheck += 1;
  const current = latestCheck;
  checking.value = true;
  error.value = '';
  result.value = null;
  try {
    const { data } = await ConversationApi.checkProductionUpload(
      conversationId.value,
      payload()
    );
    if (current !== latestCheck) return;
    result.value = data;
    if (data.ok) {
      order.value = data.order;
      denier.value = data.denier;
    } else {
      error.value = data.error;
    }
  } catch (requestError) {
    if (current !== latestCheck) return;
    error.value = requestError.response?.data?.error || label('CHECK_FAILED');
  } finally {
    if (current === latestCheck) checking.value = false;
  }
}

function open(selected) {
  file.value = selected;
  order.value = '';
  denier.value = null;
  dialog.value.open();
  check();
}

function selectDenier(value) {
  if (denier.value === value) return;
  denier.value = value;
  check();
}

async function confirm() {
  // Enter in the order field submits the dialog too: check a new number first.
  if (!canConfirm.value) {
    if (!checking.value) check();
    return;
  }
  starting.value = true;
  try {
    await ConversationApi.startProductionUpload(conversationId.value, {
      ...payload(),
      token: result.value.token,
    });
    startedIds.value.push(file.value.id);
    dialog.value.close();
  } catch (requestError) {
    error.value = requestError.response?.data?.error || label('START_FAILED');
  } finally {
    starting.value = false;
  }
}
</script>

<template>
  <div class="flex flex-col gap-3 border-t border-n-weak pt-3">
    <div v-for="item in files" :key="item.id" class="flex flex-col gap-1.5">
      <p v-if="files.length > 1" class="mb-0 break-all text-sm">
        {{ item.name }}
      </p>
      <template v-if="item.upload?.status === 'done'">
        <p class="mb-0 text-sm font-medium text-n-teal-11" role="status">
          {{ label('DONE', item.upload) }}
        </p>
        <p
          v-for="warning in item.upload.warnings"
          :key="warning"
          class="mb-0 text-sm"
        >
          {{ warning }}
        </p>
      </template>
      <Button
        v-else-if="isAdmin"
        size="sm"
        class="w-fit"
        icon="i-lucide-upload"
        :label="label(isRunning(item) ? 'RUNNING' : 'UPLOAD')"
        :is-loading="isRunning(item)"
        :disabled="isRunning(item)"
        @click="open(item)"
      />
      <p
        v-if="item.upload?.error"
        class="mb-0 text-sm text-n-ruby-11"
        role="alert"
      >
        {{ item.upload.error }}
      </p>
    </div>
    <Dialog
      v-if="isAdmin"
      ref="dialog"
      width="lg"
      overflow-y-auto
      :title="label('TITLE')"
      :confirm-button-label="label(canConfirm ? 'UPLOAD' : 'RECHECK')"
      :is-loading="starting"
      :disable-confirm-button="checking"
      @confirm="confirm"
    >
      <div class="flex flex-col gap-4 text-sm text-n-slate-12">
        <p class="mb-0 break-all text-n-slate-11">{{ file.name }}</p>
        <Input
          v-model="order"
          :label="label('ORDER')"
          :placeholder="label('ORDER_PLACEHOLDER')"
          :disabled="checking"
        />
        <p v-if="checking" class="mb-0 text-n-slate-11" role="status">
          {{ label('CHECKING') }}
        </p>
        <p v-if="error" class="mb-0 text-n-ruby-11" role="alert">
          {{ error }}
        </p>
        <template v-if="result?.ok && !orderChanged">
          <p
            v-for="warning in result.warnings"
            :key="warning"
            class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2 text-n-amber-12"
          >
            {{ warning }}
          </p>
          <dl class="mb-0 grid grid-cols-[auto_1fr] gap-x-6 gap-y-2">
            <template v-for="[key, value] in specs" :key="key">
              <dt class="text-n-slate-11">{{ label(key) }}</dt>
              <dd class="mb-0">{{ value }}</dd>
            </template>
            <dt class="text-n-slate-11">{{ label('COLORS') }}</dt>
            <dd class="mb-0 flex flex-col gap-1">
              <span
                v-for="color in result.colors"
                :key="color.code"
                class="flex items-center gap-2"
              >
                <span
                  class="size-4 shrink-0 rounded border border-n-weak"
                  :style="{ backgroundColor: color.hex }"
                />
                {{ `${color.code} · ${color.thread} · ${color.share}%` }}
              </span>
            </dd>
            <dt class="self-center text-n-slate-11">{{ label('DENIER') }}</dt>
            <dd class="mb-0 flex gap-2">
              <Button
                v-for="value in DENIERS"
                :key="value"
                type="button"
                size="sm"
                :variant="value === denier ? 'solid' : 'faded'"
                :color="value === denier ? 'blue' : 'slate'"
                :aria-pressed="value === denier"
                :label="String(value)"
                @click="selectDenier(value)"
              />
            </dd>
          </dl>
        </template>
      </div>
    </Dialog>
  </div>
</template>
