import { computed, ref, watch } from 'vue';

// FRESHDESK-SKIN: phone browsers refresh when the page is pulled down from the
// top; this is the same gesture at the bottom. A drag that starts with the
// page already at its end, and travels this far up, refreshes on release.
export const PULL_THRESHOLD = 90;
// Small drags are taps or scroll jitter: show nothing until then.
const HINT_DISTANCE = 24;
const BOTTOM_TOLERANCE = 2;

// Typing areas keep their own gestures, and a refresh there could lose text.
const IGNORED_TARGETS =
  'input, textarea, select, [contenteditable="true"], [data-freshdesk-composer], [aria-busy="true"]';

const isScrollable = el => {
  if (el.scrollHeight <= el.clientHeight + BOTTOM_TOLERANCE) return false;
  return /^(auto|scroll)$/.test(getComputedStyle(el).overflowY);
};

const isAtBottom = el =>
  el.scrollHeight - el.clientHeight - el.scrollTop <= BOTTOM_TOLERANCE;

const isTyping = () =>
  Boolean(
    document.activeElement?.matches?.(
      'input, textarea, [contenteditable="true"]'
    )
  );

export function usePullUpToRefresh(containerRef, { onRefresh, isDisabled }) {
  const distance = ref(0);
  const isRefreshing = ref(false);
  let start = null;

  const reset = () => {
    start = null;
    distance.value = 0;
  };

  // Everything that can scroll between the finger and the container must
  // already be at its end, otherwise the drag is an ordinary scroll.
  const isPageAtBottom = target => {
    let el = target;
    while (el) {
      if (isScrollable(el) && !isAtBottom(el)) return false;
      if (el === containerRef.value) break;
      el = el.parentElement;
    }
    return true;
  };

  const onTouchStart = event => {
    reset();
    if (event.touches.length !== 1 || isRefreshing.value || isDisabled()) {
      return;
    }
    const { target } = event;
    if (target.closest(IGNORED_TARGETS) || isTyping()) return;
    if (!isPageAtBottom(target)) return;
    const { clientX, clientY } = event.touches[0];
    start = { x: clientX, y: clientY, target };
  };

  const onTouchMove = event => {
    if (!start) return;
    if (event.touches.length !== 1) {
      reset();
      return;
    }
    const { clientX, clientY } = event.touches[0];
    const up = start.y - clientY;
    const sideways = Math.abs(clientX - start.x);
    distance.value = up > HINT_DISTANCE && up > sideways ? up : 0;
  };

  const onTouchEnd = () => {
    // Checked again: more tickets may have loaded below during the drag.
    const shouldRefresh =
      start &&
      distance.value >= PULL_THRESHOLD &&
      !isDisabled() &&
      isPageAtBottom(start.target);
    reset();
    if (!shouldRefresh) return;
    isRefreshing.value = true;
    onRefresh();
  };

  const listeners = {
    touchstart: onTouchStart,
    touchmove: onTouchMove,
    touchend: onTouchEnd,
    touchcancel: reset,
  };
  watch(
    containerRef,
    (el, _, onCleanup) => {
      if (!el) return;
      Object.entries(listeners).forEach(([name, listener]) =>
        el.addEventListener(name, listener, { passive: true })
      );
      onCleanup(() =>
        Object.entries(listeners).forEach(([name, listener]) =>
          el.removeEventListener(name, listener)
        )
      );
    },
    { immediate: true }
  );

  return {
    isPulling: computed(() => distance.value > 0),
    isReady: computed(() => distance.value >= PULL_THRESHOLD),
    isRefreshing,
  };
}
