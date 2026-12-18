import { ref } from 'vue';
import { mount } from '@vue/test-utils';
import { createI18n } from 'vue-i18n';
import EmailMeta from '../EmailMeta.vue';
import { MESSAGE_TYPES } from '../../../constants';

const context = {};
vi.mock('../../../provider.js', () => ({ useMessageContext: () => context }));

const i18n = createI18n({
  legacy: false,
  locale: 'en',
  messages: {
    en: {
      CHAT_LIST: {
        FRESHDESK_DETAIL: {
          REPLIED_VIA_EMAIL: 'replied via email',
          REPORTED_VIA_EMAIL: 'reported via email',
        },
      },
      EMAIL_HEADER: { TO: 'To', CC: 'Cc', BCC: 'Bcc' },
    },
  },
});

const render = ({ messageType, sender, contentAttributes }) => {
  Object.assign(context, {
    messageType: ref(messageType),
    sender: ref(sender),
    contentAttributes: ref(contentAttributes),
    status: ref('sent'),
    createdAt: ref(1765900000),
  });
  return mount(EmailMeta, { global: { plugins: [i18n] } });
};

describe('EmailMeta', () => {
  it('shows the header on an agent reply stored without addresses', () => {
    const wrapper = render({
      messageType: MESSAGE_TYPES.OUTGOING,
      sender: { name: 'Libero Segato' },
      contentAttributes: { ccEmails: [], bccEmails: [], toEmails: [] },
    });
    expect(wrapper.find('section').isVisible()).toBe(true);
    expect(wrapper.text()).toContain('replied via email');
    expect(wrapper.text()).toMatch(/ago|\d{4}/);
  });

  it('still shows the header on a customer email', () => {
    const wrapper = render({
      messageType: MESSAGE_TYPES.INCOMING,
      sender: { name: 'Alex Pinos' },
      contentAttributes: { email: { from: ['alex@example.com'] } },
    });
    expect(wrapper.find('section').isVisible()).toBe(true);
    expect(wrapper.text()).toContain('reported via email');
    expect(wrapper.text()).toContain('Alex Pinos');
  });
});
