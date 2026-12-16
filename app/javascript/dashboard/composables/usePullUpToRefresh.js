import { computed, ref, watch } from 'vue';

// FRESHDESK-SKIN: phone browsers refresh when the page is pulled down from the
// top; this is the same gesture at the bottom. Once the page has reached its
// end, dragging this much further up refreshes on release - in the same
// movement that scrolled there, or in a new one.
export const PULL_THRESHOLD = 70;
// Small drags are taps or scroll jitter: show nothing until then.
const HINT_DISTANCE = 16;
const BOTTOM_TOLERANCE = 2;

// Typing areas keep their own gestures, and a refresh there could lose text.
const IGNORED_TARGETS =
  'input, textarea, select, [contenteditable="true"], [data-freshdesk-composer]';

const isAtEnd = el =>
  el.getAttribute('aria-busy') !== 'true' &&
  el.scrollHeight - el.clientHeight - el.scrollTop <= BOTTOM_TOLERANCE;

const isTyping = () => {
  const el = document.activeElement;
  return Boolean(
    el?.matches?.('input, textarea, [contenteditable="true"]') &&
      // Safari can leave the focus on an editor that has since been hidden.
      el.getClientRects().length
  );
};

export function usePullUpToRefresh(containerRef, { onRefresh, isDisabled }) {
  const distance = ref(0);
  const isRefreshing = ref(false);
  // Everything that can scroll between the finger and the container.
  let scrollers = [];
  // Where the finger was when the page reached its end.
  let anchor = null;
  let stopTracking = () => {};

  const reset = () => {
    stopTracking();
    stopTracking = () => {};
    scrollers = [];
    anchor = null;
    distance.value = 0;
  };

  const findScrollers = target => {
    const found = [];
    let el = target;
    while (el) {
      if (/^(auto|scroll)$/.test(getComputedStyle(el).overflowY)) {
        found.push(el);
      }
      if (el === containerRef.value) break;
      el = el.parentElement;
    }
    return found;
  };

  const track = ({ clientX: x, clientY: y }) => {
    if (!scrollers.every(isAtEnd)) {
      anchor = null;
      distance.value = 0;
      return;
    }
    anchor = anchor || { x, y };
    const up = anchor.y - y;
    const sideways = Math.abs(x - anchor.x);
    distance.value = up > HINT_DISTANCE && up > sideways ? up : 0;
  };

  const onTouchMove = event => {
    if (event.touches.length === 1) track(event.touches[0]);
    else reset();
  };

  const onTouchEnd = () => {
    // Checked again: more tickets may have loaded below since the last move.
    const shouldRefresh =
      distance.value >= PULL_THRESHOLD &&
      !isDisabled() &&
      scrollers.every(isAtEnd);
    reset();
    if (!shouldRefresh) return;
    isRefreshing.value = true;
    onRefresh();
  };

  const onTouchStart = event => {
    reset();
    if (event.touches.length !== 1 || isRefreshing.value || isDisabled()) {
      return;
    }
    const { target } = event;
    if (target.closest(IGNORED_TARGETS) || isTyping()) return;

    scrollers = findScrollers(target);
    // Listened for on the touched element itself: the ticket list removes
    // cards that scroll away, and a removed element's touches no longer
    // bubble up to the container.
    const listeners = {
      touchmove: onTouchMove,
      touchend: onTouchEnd,
      touchcancel: reset,
    };
    Object.entries(listeners).forEach(([name, listener]) =>
      target.addEventListener(name, listener, { passive: true })
    );
    stopTracking = () =>
      Object.entries(listeners).forEach(([name, listener]) =>
        target.removeEventListener(name, listener)
      );
    track(event.touches[0]);
  };

  watch(
    containerRef,
    (el, _, onCleanup) => {
      if (!el) return;
      el.addEventListener('touchstart', onTouchStart, { passive: true });
      onCleanup(() => {
        el.removeEventListener('touchstart', onTouchStart);
        reset();
      });
    },
    { immediate: true }
  );

  return {
    isPulling: computed(() => distance.value > 0),
    isReady: computed(() => distance.value >= PULL_THRESHOLD),
    isRefreshing,
  };
}
