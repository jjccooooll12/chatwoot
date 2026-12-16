<script setup>
import { computed, toRef } from 'vue';
import { useI18n } from 'vue-i18n';
import { usePullUpToRefresh } from 'dashboard/composables/usePullUpToRefresh';

const props = defineProps({
  // The element the gesture is listened for on.
  container: { type: Object, default: null },
  disabled: { type: Boolean, default: false },
});

const { t } = useI18n();

// A full reload, exactly what the browser's own pull from the top does.
const { isPulling, isReady, isRefreshing } = usePullUpToRefresh(
  toRef(props, 'container'),
  {
    onRefresh: () => window.location.reload(),
    isDisabled: () => props.disabled,
  }
);

const label = computed(() => {
  if (isRefreshing.value) return t('CHAT_LIST.FRESHDESK_MOBILE.REFRESHING');
  return isReady.value
    ? t('CHAT_LIST.FRESHDESK_MOBILE.RELEASE_TO_REFRESH')
    : t('CHAT_LIST.FRESHDESK_MOBILE.PULL_TO_REFRESH');
});
</script>

<template>
  <div
    v-show="isPulling || isRefreshing"
    role="status"
    class="pointer-events-none fixed inset-x-0 bottom-24 z-40 flex justify-center"
  >
    <span
      class="inline-flex h-11 items-center gap-2 rounded-full border border-fd-border bg-fd-surface px-4 text-sm font-medium text-fd-text shadow-lg"
    >
      <span
        class="size-5 text-fd-primary"
        :class="
          isRefreshing
            ? 'i-lucide-loader-2 animate-spin'
            : [
                'i-lucide-arrow-up transition-transform',
                isReady && 'rotate-180',
              ]
        "
      />
      {{ label }}
    </span>
  </div>
</template>
