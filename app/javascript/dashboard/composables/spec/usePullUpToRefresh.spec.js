import { defineComponent, h, nextTick, ref } from 'vue';
import { mount } from '@vue/test-utils';
import { PULL_THRESHOLD, usePullUpToRefresh } from '../usePullUpToRefresh';

const touch = (el, type, y, x = 0) => {
  const event = new Event(type, { bubbles: true });
  event.touches = type === 'touchend' ? [] : [{ clientX: x, clientY: y }];
  el.dispatchEvent(event);
};

describe('usePullUpToRefresh', () => {
  let wrapper;
  let onRefresh;
  let disabled;
  let pull;

  const setScroll = (el, { top, height = 1000, client = 400 }) => {
    Object.defineProperties(el, {
      scrollTop: { value: top, configurable: true },
      scrollHeight: { value: height, configurable: true },
      clientHeight: { value: client, configurable: true },
    });
  };
  const list = () => wrapper.find('.list').element;
  const row = () => wrapper.find('.row').element;
  const drag = (el, by, sideways = 0) => {
    touch(el, 'touchstart', 600);
    touch(el, 'touchmove', 600 - by, sideways);
    touch(el, 'touchend');
  };

  beforeEach(async () => {
    onRefresh = vi.fn();
    disabled = false;
    const Host = defineComponent({
      setup() {
        const root = ref(null);
        pull = usePullUpToRefresh(root, {
          onRefresh,
          isDisabled: () => disabled,
        });
        return () =>
          h('main', { ref: root }, [
            h('div', { class: 'list', style: 'overflow-y: auto' }, [
              h('p', { class: 'row' }),
              h('div', { 'data-freshdesk-composer': '' }, [
                h('p', { class: 'composer' }),
              ]),
            ]),
          ]);
      },
    });
    wrapper = mount(Host, { attachTo: document.body });
    setScroll(list(), { top: 600 });
    await nextTick();
  });

  afterEach(() => wrapper.unmount());

  it('refreshes once on release after a long pull from the bottom', () => {
    drag(row(), PULL_THRESHOLD + 10);
    drag(row(), PULL_THRESHOLD + 10);
    expect(onRefresh).toHaveBeenCalledTimes(1);
  });

  it('tells the agent when letting go will refresh', () => {
    touch(row(), 'touchstart', 600);
    touch(row(), 'touchmove', 570);
    expect([pull.isPulling.value, pull.isReady.value]).toEqual([true, false]);
    touch(row(), 'touchmove', 600 - PULL_THRESHOLD);
    expect(pull.isReady.value).toBe(true);
    expect(onRefresh).not.toHaveBeenCalled();
  });

  it('ignores short, sideways and downward drags', () => {
    drag(row(), PULL_THRESHOLD - 1);
    drag(row(), PULL_THRESHOLD + 10, 300);
    drag(row(), -200);
    expect(onRefresh).not.toHaveBeenCalled();
  });

  it('refreshes when one movement scrolls to the end and keeps pulling', () => {
    setScroll(list(), { top: 300 });
    touch(row(), 'touchstart', 600);
    touch(row(), 'touchmove', 400);
    setScroll(list(), { top: 600 });
    touch(row(), 'touchmove', 300);
    expect(pull.isPulling.value).toBe(false);
    touch(row(), 'touchmove', 300 - PULL_THRESHOLD);
    touch(row(), 'touchend');
    expect(onRefresh).toHaveBeenCalledTimes(1);
  });

  it('keeps following the finger when the touched row is removed', () => {
    const touched = row();
    touch(touched, 'touchstart', 600);
    touched.remove();
    touch(touched, 'touchmove', 400);
    touch(touched, 'touchend');
    expect(onRefresh).toHaveBeenCalledTimes(1);
  });

  it('ignores a scroll that only just reaches the end', () => {
    setScroll(list(), { top: 300 });
    touch(row(), 'touchstart', 600);
    touch(row(), 'touchmove', 400);
    setScroll(list(), { top: 600 });
    touch(row(), 'touchmove', 300);
    touch(row(), 'touchmove', 300 - PULL_THRESHOLD + 1);
    touch(row(), 'touchend');
    expect(onRefresh).not.toHaveBeenCalled();
  });

  it('does not refresh when more items loaded below during the pull', () => {
    touch(row(), 'touchstart', 600);
    touch(row(), 'touchmove', 400);
    setScroll(list(), { top: 600, height: 2000 });
    touch(row(), 'touchend');
    expect(onRefresh).not.toHaveBeenCalled();
  });

  it('ignores the composer, loading lists and disabled state', () => {
    drag(wrapper.find('.composer').element, 200);
    list().setAttribute('aria-busy', 'true');
    drag(row(), 200);
    list().removeAttribute('aria-busy');
    disabled = true;
    drag(row(), 200);
    expect(onRefresh).not.toHaveBeenCalled();
  });
});
