// FRESHDESK-SKIN: pinch to zoom, drag to move and double-tap on phones in GalleryView.
import { ref, computed } from 'vue';

const MAX_SCALE = 5;
const DOUBLE_TAP_MS = 300;
const DOUBLE_TAP_SCALE = 2.5;

const distance = (a, b) =>
  Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY);

export const useTouchZoom = () => {
  const scale = ref(1);
  const x = ref(0);
  const y = ref(0);
  let start = null;
  let lastTap = 0;

  const clampPan = () => {
    if (scale.value <= 1) {
      scale.value = 1;
      x.value = 0;
      y.value = 0;
    }
  };

  const onTouchStart = e => {
    const [a, b] = e.touches;
    if (b) {
      start = { mode: 'pinch', dist: distance(a, b), scale: scale.value };
    } else if (a) {
      start = {
        mode: 'pan',
        px: a.clientX,
        py: a.clientY,
        x: x.value,
        y: y.value,
      };
    }
  };

  const onTouchMove = e => {
    if (!start) return;
    const [a, b] = e.touches;
    if (start.mode === 'pinch' && b) {
      e.preventDefault();
      scale.value = Math.min(
        MAX_SCALE,
        Math.max(1, (start.scale * distance(a, b)) / start.dist)
      );
    } else if (start.mode === 'pan' && a && scale.value > 1) {
      e.preventDefault();
      x.value = start.x + (a.clientX - start.px) / scale.value;
      y.value = start.y + (a.clientY - start.py) / scale.value;
    }
  };

  const onTouchEnd = e => {
    if (e.touches.length === 0) {
      const now = Date.now();
      const t = e.changedTouches?.[0];
      const isTap =
        start?.mode === 'pan' &&
        t &&
        Math.hypot(t.clientX - start.px, t.clientY - start.py) < 10;
      if (!isTap) {
        lastTap = 0;
      } else if (now - lastTap < DOUBLE_TAP_MS) {
        e.preventDefault();
        scale.value = scale.value > 1 ? 1 : DOUBLE_TAP_SCALE;
        x.value = 0;
        y.value = 0;
        lastTap = 0;
      } else {
        lastTap = now;
      }
      start = null;
      clampPan();
    } else {
      onTouchStart(e);
    }
  };

  const reset = () => {
    scale.value = 1;
    x.value = 0;
    y.value = 0;
  };

  const touchStyle = computed(() =>
    scale.value === 1
      ? {}
      : {
          transform: `scale(${scale.value}) translate(${x.value}px, ${y.value}px)`,
        }
  );

  return {
    touchScale: scale,
    touchStyle,
    onTouchStart,
    onTouchMove,
    onTouchEnd,
    resetTouchZoom: reset,
  };
};
