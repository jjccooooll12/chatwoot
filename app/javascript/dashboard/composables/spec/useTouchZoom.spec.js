import { useTouchZoom } from '../useTouchZoom';

const touches = (...pts) => pts.map(([x, y]) => ({ clientX: x, clientY: y }));
const ev = (now, changed = now) => ({
  touches: touches(...now),
  changedTouches: touches(...changed),
  preventDefault: vi.fn(),
});

describe('useTouchZoom', () => {
  it('pinches to zoom in and back out', () => {
    const z = useTouchZoom();
    z.onTouchStart(ev([[100, 100], [200, 100]]));
    z.onTouchMove(ev([[50, 100], [250, 100]]));
    expect(z.touchScale.value).toBe(2);
    z.onTouchMove(ev([[140, 100], [160, 100]]));
    expect(z.touchScale.value).toBe(1);
  });

  it('double-tap toggles zoom, and a drag is not a tap', () => {
    const z = useTouchZoom();
    const tap = () => {
      z.onTouchStart(ev([[10, 10]]));
      z.onTouchEnd(ev([], [[10, 10]]));
    };
    tap();
    tap();
    expect(z.touchScale.value).toBe(2.5);
    expect(z.touchStyle.value.transform).toContain('scale(2.5)');
    z.onTouchStart(ev([[10, 10]]));
    z.onTouchMove(ev([[60, 10]]));
    z.onTouchEnd(ev([], [[60, 10]]));
    expect(z.touchScale.value).toBe(2.5);
    tap();
    tap();
    expect(z.touchScale.value).toBe(1);
  });
});
