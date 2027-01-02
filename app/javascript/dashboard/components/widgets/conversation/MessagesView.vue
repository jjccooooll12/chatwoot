<script>
import { inject, ref, provide, useTemplateRef } from 'vue';
import { useElementSize } from '@vueuse/core';
// composable
import { useAlert } from 'dashboard/composables';
import { useLabelSuggestions } from 'dashboard/composables/useLabelSuggestions';
import { useSnakeCase } from 'dashboard/composables/useTransformKeys';
import { useIsMobile } from 'dashboard/composables/useIsMobile';
import { conversationAiDraft } from 'dashboard/composables/useConversationAiDraft';

// components
import ReplyBox from './ReplyBox.vue';
import MessageList from 'next/message/MessageList.vue';
import { ConversationAttachmentComposer } from 'next/message/provider';
import { REPLY_EDITOR_MODES } from 'dashboard/components/widgets/WootWriter/constants';
import ConversationLabelSuggestion from './conversation/LabelSuggestion.vue';
import Banner from 'dashboard/components/ui/Banner.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import ResizableEditorWrapper from './ResizableEditorWrapper.vue';
import SendAsEmailDialog from './SendAsEmailDialog.vue';
import AiPromptPanel from './AiPromptPanel.vue';

// stores and apis
import { mapGetters } from 'vuex';

// mixins
import inboxMixin, { INBOX_FEATURES } from 'shared/mixins/inboxMixin';

// utils
import { emitter } from 'shared/helpers/mitt';
import { getTypingUsersText } from '../../../helper/commons';
import { isChatAgentStopped } from '../../../helper/chatAgent';
import { calculateScrollTop } from './helpers/scrollTopCalculationHelper';
import {
  calculateTopAlignedScrollTop,
  findLatestMessageIds,
} from './helpers/latestMessageHelper';
import { LocalStorage } from 'shared/helpers/localStorage';
import {
  filterDuplicateSourceMessages,
  getReadMessages,
  getUnreadMessages,
} from 'dashboard/helper/conversationHelper';

// constants
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { REPLY_POLICY } from 'shared/constants/links';
import { MESSAGE_TYPE } from 'shared/constants/messages';
import { CONTENT_TYPES } from 'next/message/constants';
import wootConstants from 'dashboard/constants/globals';
import { LOCAL_STORAGE_KEYS } from 'dashboard/constants/localStorage';
import { INBOX_TYPES } from 'dashboard/helper/inbox';

// Breathing room left above the newest message when a ticket is opened, so it
// reads as the top of the view rather than being flush against the edge.
// Matches the message list's own `pt-4` / `scroll-pt-4`.
const LATEST_MESSAGE_TOP_GAP = 16;

// How long after opening a ticket we keep pulling the view back onto the newest
// message as the thread loads in. It only acts when the thread actually changes,
// and any real scroll gesture ends it early, so this is just the outer bound for
// a slow-loading thread.
const LATEST_MESSAGE_FOLLOW_MS = 5000;

// A scroll event cannot tell us whether the agent scrolled: it also fires for
// our own scrolling and for the browser's scroll anchoring as older messages
// load in above the viewport. These gestures are unambiguous.
const USER_SCROLL_EVENTS = ['wheel', 'touchmove', 'keydown'];

export default {
  components: {
    MessageList,
    ReplyBox,
    Banner,
    ConversationLabelSuggestion,
    Spinner,
    ResizableEditorWrapper,
    SendAsEmailDialog,
    AiPromptPanel,
  },
  mixins: [inboxMixin],
  setup() {
    const conversationPanelRef = ref(null);
    const resizableEditorWrapperRef = ref(null);
    const replyBoxRef = ref(null);
    // The ticket composer stays hidden until the agent starts a draft.
    const composerOpen = ref(false);
    const aiPromptOpen = ref(false);
    const sendAsEmailDialogRef = ref(null);
    const messagesViewRef = useTemplateRef('messagesViewRef');
    const topBannerRef = useTemplateRef('topBannerRef');
    const { height: containerHeight } = useElementSize(messagesViewRef);
    const { height: topBannerHeight } = useElementSize(topBannerRef);
    const isMobile = useIsMobile();
    const aiDraft = inject(conversationAiDraft, {});

    const {
      captainTasksEnabled,
      isLabelSuggestionFeatureEnabled,
      getLabelSuggestions,
    } = useLabelSuggestions();

    provide('contextMenuElementTarget', conversationPanelRef);
    provide(ConversationAttachmentComposer, {
      canAttach: conversationId =>
        composerOpen.value &&
        replyBoxRef.value?.canReuseConversationAttachment(conversationId),
      isAttached: id => replyBoxRef.value?.hasReusedAttachment(id),
      attach: (attachment, conversationId) =>
        replyBoxRef.value?.reuseConversationAttachment(
          attachment,
          conversationId
        ),
    });

    return {
      captainTasksEnabled,
      getLabelSuggestions,
      isLabelSuggestionFeatureEnabled,
      conversationPanelRef,
      resizableEditorWrapperRef,
      replyBoxRef,
      composerOpen,
      aiPromptOpen,
      sendAsEmailDialogRef,
      messagesViewRef,
      topBannerRef,
      containerHeight,
      topBannerHeight,
      isMobile,
      ...aiDraft,
    };
  },
  data() {
    return {
      isLoadingPrevious: true,
      heightBeforeLoad: null,
      conversationPanel: null,
      hasUserScrolled: false,
      isProgrammaticScroll: false,
      messageSentSinceOpened: false,
      labelSuggestions: [],
      // Activity log lines (status/priority/assignment changes) are hidden from
      // the thread by default and only revealed via the toolbar's Activities button.
      showActivities: false,
      // Timestamp until which we keep the view pinned to the newest message.
      followLatestMessageUntil: 0,
      composerChromeObserver: null,
    };
  },

  computed: {
    ...mapGetters({
      currentChat: 'getSelectedChat',
      currentUserId: 'getCurrentUserID',
      currentUser: 'getCurrentUser',
      listLoadingStatus: 'getAllMessagesLoaded',
      currentAccountId: 'getCurrentAccountId',
    }),
    composerAvatarInitial() {
      const user = this.currentUser || {};
      return (user.name || user.email || 'U').charAt(0).toUpperCase();
    },
    isOpen() {
      return this.currentChat?.status === wootConstants.STATUS_TYPE.OPEN;
    },
    shouldShowLabelSuggestions() {
      return (
        this.isOpen &&
        this.captainTasksEnabled &&
        this.isLabelSuggestionFeatureEnabled &&
        !this.messageSentSinceOpened
      );
    },
    inboxId() {
      return this.currentChat.inbox_id;
    },
    inbox() {
      return this.$store.getters['inboxes/getInbox'](this.inboxId);
    },
    typingUsersList() {
      const userList = this.$store.getters[
        'conversationTypingStatus/getUserList'
      ](this.currentChat.id);
      return userList;
    },
    isAnyoneTyping() {
      const userList = this.typingUsersList;
      return userList.length !== 0;
    },
    typingUserNames() {
      const userList = this.typingUsersList;
      if (this.isAnyoneTyping) {
        const [i18nKey, params] = getTypingUsersText(userList);
        return this.$t(i18nKey, params);
      }

      return '';
    },
    getMessages() {
      const allMessages = this.currentChat.messages || [];
      const messages = this.showActivities
        ? allMessages
        : allMessages.filter(
            m =>
              m.message_type !== MESSAGE_TYPE.ACTIVITY ||
              m.content_attributes?.activity?.type === 'conversation_merged'
          );
      if (this.isAWhatsAppChannel) {
        return filterDuplicateSourceMessages(messages);
      }
      return messages;
    },
    latestMessageIds() {
      return findLatestMessageIds(this.getMessages);
    },
    latestMessageId() {
      return this.latestMessageIds[0] ?? null;
    },
    // Changes both when a message is appended (new id) and when an older page
    // loads (higher count, pushing the newest message further down).
    threadAnchor() {
      return `${this.getMessages.length}:${this.latestMessageId}`;
    },
    // A voice ticket reads top-down like an email/ticket thread (the call
    // summary is the one thing that matters, not a running back-and-forth),
    // so it shouldn't get the chat-style "first:mt-auto" trick further down
    // that bottom-anchors short conversations near the composer - that left
    // a lone call card stranded at the very bottom with a large empty gap
    // above it instead of sitting in its natural top-of-thread position.
    isVoiceCallConversation() {
      return (this.currentChat.messages || []).some(
        m => m.content_type === CONTENT_TYPES.VOICE_CALL
      );
    },
    // Voice tickets need the same "send as email" escape hatch as live
    // chat - hides itself again once the conversation is actually on the
    // email inbox (isAnEmailChannel), same as the web-widget case already
    // does implicitly (isAWebWidgetInbox goes false once switched).
    chatAgentStopped() {
      return isChatAgentStopped(this.currentChat);
    },
    chatAgentLabel() {
      return this.$t(
        this.chatAgentStopped
          ? 'CHAT_LIST.FRESHDESK_DETAIL.CHAT_AGENT.PLAY'
          : 'CHAT_LIST.FRESHDESK_DETAIL.CHAT_AGENT.STOP'
      );
    },
    chatAgentTitle() {
      return this.$t(
        this.chatAgentStopped
          ? 'CHAT_LIST.FRESHDESK_DETAIL.CHAT_AGENT.PLAY_HINT'
          : 'CHAT_LIST.FRESHDESK_DETAIL.CHAT_AGENT.STOP_HINT'
      );
    },
    canSendAsEmail() {
      return (
        !this.isAnEmailChannel &&
        (this.isAWebWidgetInbox || this.isVoiceCallConversation)
      );
    },
    readMessages() {
      return getReadMessages(
        this.getMessages,
        this.currentChat.agent_last_seen_at
      );
    },
    unReadMessages() {
      return getUnreadMessages(
        this.getMessages,
        this.currentChat.agent_last_seen_at
      );
    },
    shouldShowSpinner() {
      return (
        (this.currentChat && this.currentChat.dataFetched === undefined) ||
        (!this.listLoadingStatus && this.isLoadingPrevious)
      );
    },
    // Check there is a instagram inbox exists with the same instagram_id
    hasDuplicateInstagramInbox() {
      const instagramId = this.inbox.instagram_id;
      const { additional_attributes: additionalAttributes = {} } = this.inbox;
      const instagramInbox =
        this.$store.getters['inboxes/getInstagramInboxByInstagramId'](
          instagramId
        );

      return (
        this.inbox.channel_type === INBOX_TYPES.FB &&
        additionalAttributes.type === 'instagram_direct_message' &&
        instagramInbox
      );
    },
    replyWindowBannerMessage() {
      if (this.isAWhatsAppChannel) {
        return this.$t('CONVERSATION.TWILIO_WHATSAPP_CAN_REPLY');
      }
      if (this.isAPIInbox) {
        const { additional_attributes: additionalAttributes = {} } = this.inbox;
        if (additionalAttributes) {
          const {
            agent_reply_time_window_message: agentReplyTimeWindowMessage,
            agent_reply_time_window: agentReplyTimeWindow,
          } = additionalAttributes;
          return (
            agentReplyTimeWindowMessage ||
            this.$t('CONVERSATION.API_HOURS_WINDOW', {
              hours: agentReplyTimeWindow,
            })
          );
        }
        return '';
      }
      return this.$t('CONVERSATION.CANNOT_REPLY');
    },
    replyWindowLink() {
      if (this.isAFacebookInbox || this.isAnInstagramChannel) {
        return REPLY_POLICY.FACEBOOK;
      }
      if (this.isAWhatsAppCloudChannel) {
        return REPLY_POLICY.WHATSAPP_CLOUD;
      }
      if (this.isATiktokChannel) {
        return REPLY_POLICY.TIKTOK;
      }
      if (!this.isAPIInbox) {
        return REPLY_POLICY.TWILIO_WHATSAPP;
      }
      return '';
    },
    replyWindowLinkText() {
      if (
        this.isAWhatsAppChannel ||
        this.isAFacebookInbox ||
        this.isAnInstagramChannel
      ) {
        return this.$t('CONVERSATION.24_HOURS_WINDOW');
      }
      if (this.isATiktokChannel) {
        return this.$t('CONVERSATION.48_HOURS_WINDOW');
      }
      if (!this.isAPIInbox) {
        return this.$t('CONVERSATION.TWILIO_WHATSAPP_24_HOURS_WINDOW');
      }
      return '';
    },
    unreadMessageCount() {
      return this.currentChat.unread_count || 0;
    },
    unreadMessageLabel() {
      const count =
        this.unreadMessageCount > 9 ? '9+' : this.unreadMessageCount;
      const label =
        this.unreadMessageCount > 1
          ? 'CONVERSATION.UNREAD_MESSAGES'
          : 'CONVERSATION.UNREAD_MESSAGE';
      return `${count} ${this.$t(label)}`;
    },
    inboxSupportsReplyTo() {
      const incoming = this.inboxHasFeature(INBOX_FEATURES.REPLY_TO);
      const outgoing =
        this.inboxHasFeature(INBOX_FEATURES.REPLY_TO_OUTGOING) &&
        !this.is360DialogWhatsAppChannel;

      return { incoming, outgoing };
    },
  },

  watch: {
    currentChat(newChat, oldChat) {
      if (newChat.id === oldChat.id) {
        return;
      }
      this.fetchAllAttachmentsFromCurrentChat();
      this.fetchSuggestions();
      this.messageSentSinceOpened = false;
      this.composerOpen = false;
      this.aiPromptOpen = false;
      this.showActivities = false;
      this.resetReplyEditorHeight();
      this.hasUserScrolled = false;
      this.followLatestMessage();
    },
    // A ticket opens before its thread does: the list only carries the newest
    // message, and the rest arrives a moment later and pushes it down the page.
    // Re-align whenever that happens, until the agent takes over.
    threadAnchor() {
      if (Date.now() > this.followLatestMessageUntil) return;
      this.queueScrollToLatestMessage();
    },
    composerOpen(isOpen) {
      if (!isOpen) this.stopObservingComposerChrome();
    },
  },

  created() {
    emitter.on(BUS_EVENTS.SCROLL_TO_MESSAGE, this.onScrollToMessage);
    // when a message is sent we set the flag to true this hides the label suggestions,
    // until the chat is changed and the flag is reset in the watch for currentChat
    emitter.on(BUS_EVENTS.MESSAGE_SENT, this.onMessageSent);
    // Freshdesk: the toolbar's Reply / Note / Forward reveals the composer.
    emitter.on('freshdesk:set-reply-mode', this.startCompose);
    emitter.on('freshdesk:use-ai-draft', this.onUseAiDraft);
    // Freshdesk: the toolbar's Activities button reveals the hidden activity log.
    emitter.on('freshdesk:toggle-activities', this.onToggleActivities);
  },

  mounted() {
    this.addScrollListener();
    this.fetchAllAttachmentsFromCurrentChat();
    this.fetchSuggestions();
  },

  unmounted() {
    this.removeBusListeners();
    this.removeScrollListener();
    this.stopObservingComposerChrome();
  },

  methods: {
    async toggleChatAgent() {
      const { id, messages, custom_attributes: attributes } = this.currentChat;
      const stop = !this.chatAgentStopped;
      await this.$store.dispatch('updateCustomAttributes', {
        conversationId: id,
        customAttributes: {
          ...attributes,
          chat_agent_stopped: stop,
          ...(!stop && {
            chat_agent_resumed_after: Math.max(
              0,
              ...messages.map(message => message.id)
            ),
          }),
        },
      });
      // The store action swallows request errors: say so if nothing changed.
      if (this.currentChat.id === id && this.chatAgentStopped !== stop) {
        useAlert(this.$t('CHAT_LIST.FRESHDESK_DETAIL.CHAT_AGENT.FAILED'));
      }
    },
    async fetchSuggestions() {
      // start empty, this ensures that the label suggestions are not shown
      this.labelSuggestions = [];

      if (this.isLabelSuggestionDismissed()) {
        return;
      }

      // Early exit if conversation already has labels - no need to suggest more
      const existingLabels = this.currentChat?.labels || [];
      if (existingLabels.length > 0) return;

      if (!this.captainTasksEnabled || !this.isLabelSuggestionFeatureEnabled) {
        return;
      }

      this.labelSuggestions = await this.getLabelSuggestions();

      // once the labels are fetched, we need to adjust the scroll
      // but we need to wait for the DOM to be updated
      // so we use the nextTick method
      this.$nextTick(() => {
        // this param is added to route, telling the UI to navigate to the message
        // it is triggered by the SCROLL_TO_MESSAGE method
        // see setActiveChat on ConversationView.vue for more info
        const { messageId } = this.$route.query;

        if (this.isAnEmailChannel) {
          this.queueScrollToLatestMessage();
          return;
        }

        // only trigger the scroll to bottom if the user has not scrolled
        // and there's no active messageId that is selected in view
        if (!messageId && !this.hasUserScrolled) {
          this.scrollToBottom();
        }
      });
    },
    isLabelSuggestionDismissed() {
      return LocalStorage.getFlag(
        LOCAL_STORAGE_KEYS.DISMISSED_LABEL_SUGGESTIONS,
        this.currentAccountId,
        this.currentChat.id
      );
    },
    fetchAllAttachmentsFromCurrentChat() {
      this.$store.dispatch('fetchAllAttachments', this.currentChat.id);
    },
    removeBusListeners() {
      emitter.off(BUS_EVENTS.SCROLL_TO_MESSAGE, this.onScrollToMessage);
      emitter.off(BUS_EVENTS.MESSAGE_SENT, this.onMessageSent);
      emitter.off('freshdesk:set-reply-mode', this.startCompose);
      emitter.off('freshdesk:use-ai-draft', this.onUseAiDraft);
      emitter.off('freshdesk:toggle-activities', this.onToggleActivities);
    },
    onToggleActivities() {
      this.showActivities = !this.showActivities;
    },
    onMessageSent() {
      this.messageSentSinceOpened = true;
    },
    onOpenComposer(mode, { greet = true } = {}) {
      this.composerOpen = true;
      // The agent asked for the composer, so it — not the newest message —
      // decides where the thread sits now.
      this.releaseLatestMessage();
      this.$nextTick(() => {
        if (
          mode === REPLY_EDITOR_MODES.REPLY ||
          mode === REPLY_EDITOR_MODES.NOTE
        ) {
          // Sets the mode AND focuses the editor with the caret at the end of
          // any existing draft text (same combined handler the header's
          // Reply/Note buttons already use via the emitter).
          this.replyBoxRef?.onFreshdeskSetReplyMode?.(mode, { greet });
        }
        this.expandComposerToFill();
        this.observeComposerChrome();
        this.scrollToComposer();
      });
    },
    // Bottom compact-composer tabs open the full editor in the chosen mode.
    // Forward has no dedicated editor mode yet, so it opens a reply.
    startCompose(mode) {
      // A voice ticket isn't a chat - replying needs a real "to" address
      // first. Route Reply through the same dialog the "Send Email" button
      // uses instead of opening a chat-style composer with nowhere to send.
      if (
        mode === REPLY_EDITOR_MODES.REPLY &&
        this.isVoiceCallConversation &&
        !this.isAnEmailChannel
      ) {
        this.openSendAsEmailDialog();
        return;
      }
      this.onOpenComposer(
        mode === REPLY_EDITOR_MODES.NOTE
          ? REPLY_EDITOR_MODES.NOTE
          : REPLY_EDITOR_MODES.REPLY,
        // A forward goes to someone else, so it isn't greeted by the
        // customer's name.
        { greet: mode !== 'FORWARD' }
      );
    },
    // "Copy to reply" on an AI draft note: the reply box opens with that text.
    onUseAiDraft(draft) {
      this.startCompose('FORWARD');
      this.$nextTick(() => this.replyBoxRef?.useAiDraft?.(draft));
    },
    openSendAsEmailDialog() {
      this.sendAsEmailDialogRef?.open();
    },
    // The conversation's channel is now email — open the reply composer so
    // the agent can write the message that actually goes out.
    onSwitchedToEmail() {
      this.startCompose(REPLY_EDITOR_MODES.REPLY);
    },
    onCloseComposer() {
      this.replyBoxRef?.saveDraft?.(
        this.currentChat.id,
        this.$store.getters['draftMessages/getReplyEditorMode']
      );
      this.composerOpen = false;
    },
    onScrollToMessage({ messageId = '' } = {}) {
      this.$nextTick(() => {
        const messageElement = document.getElementById('message' + messageId);
        if (messageElement) {
          this.isProgrammaticScroll = true;
          messageElement.scrollIntoView({ behavior: 'smooth' });
          this.fetchPreviousMessages();
        } else {
          this.scrollToBottom();
        }
      });
      this.makeMessagesRead();
    },
    // `$el` is gone once unmounted, which a queued re-align can outlive.
    // Falls back down the thread so a message that renders nothing (no content,
    // no attachments) doesn't leave the view stranded at the top.
    latestMessageElement() {
      const root = this.$el;
      if (!root) return null;
      const ids = this.latestMessageIds;
      for (let index = 0; index < ids.length; index += 1) {
        const element = root.querySelector(`#message${ids[index]}`);
        if (element) return element;
      }
      return null;
    },
    addScrollListener() {
      this.conversationPanel = this.$el.querySelector('.conversation-panel');
      this.setScrollParams();
      this.conversationPanel.addEventListener('scroll', this.handleScroll);
      USER_SCROLL_EVENTS.forEach(event =>
        this.conversationPanel.addEventListener(
          event,
          this.releaseLatestMessage,
          { passive: true }
        )
      );
      // `load` does not bubble, so it has to be caught on the way down. Mail
      // bodies are full of images that settle their height well after the
      // markup renders, pushing the newest message back down the page.
      this.conversationPanel.addEventListener(
        'load',
        this.onPanelContentLoad,
        true
      );
      this.followLatestMessage();
      this.isLoadingPrevious = false;
    },
    removeScrollListener() {
      this.conversationPanel.removeEventListener('scroll', this.handleScroll);
      USER_SCROLL_EVENTS.forEach(event =>
        this.conversationPanel.removeEventListener(
          event,
          this.releaseLatestMessage
        )
      );
      this.conversationPanel.removeEventListener(
        'load',
        this.onPanelContentLoad,
        true
      );
    },
    onPanelContentLoad() {
      if (Date.now() > this.followLatestMessageUntil) return;
      this.scrollToLatestMessage();
    },
    followLatestMessage() {
      this.followLatestMessageUntil = Date.now() + LATEST_MESSAGE_FOLLOW_MS;
      this.queueScrollToLatestMessage();
    },
    // The agent scrolled for themselves — the position is theirs from here.
    releaseLatestMessage() {
      this.followLatestMessageUntil = 0;
    },
    scrollToBottom() {
      this.isProgrammaticScroll = true;
      let relevantMessages = [];

      // label suggestions are not part of the messages list
      // so we need to handle them separately
      let labelSuggestions =
        this.conversationPanel.querySelector('.label-suggestion');

      // if there are unread messages, scroll to the first unread message
      if (this.unreadMessageCount > 0) {
        // capturing only the unread messages
        relevantMessages =
          this.conversationPanel.querySelectorAll('.message--unread');
      } else if (labelSuggestions) {
        // when scrolling to the bottom, the label suggestions is below the last message
        // so we scroll there if there are no unread messages
        // Unread messages always take the highest priority
        relevantMessages = [labelSuggestions];
      } else {
        // if there are no unread messages or label suggestion, scroll to the last message
        // capturing last message from the messages list
        relevantMessages = Array.from(
          this.conversationPanel.querySelectorAll('.message--read')
        ).slice(-1);
      }

      this.conversationPanel.scrollTop = calculateScrollTop(
        this.conversationPanel.scrollHeight,
        this.$el.scrollHeight,
        relevantMessages
      );
    },
    // Opening a ticket lands on the newest message with the history above it,
    // rather than at the start of what can be a very long thread. Returns
    // false when the message isn't in the DOM yet, so callers can retry.
    scrollToLatestMessage() {
      const panel = this.conversationPanel;
      if (!panel) return false;
      const element = this.latestMessageElement();
      if (!element) return false;

      this.isProgrammaticScroll = true;
      panel.scrollTop = calculateTopAlignedScrollTop({
        currentScrollTop: panel.scrollTop,
        elementTop: element.getBoundingClientRect().top,
        panelTop: panel.getBoundingClientRect().top,
        gap: LATEST_MESSAGE_TOP_GAP,
      });
      return true;
    },
    composerElement() {
      return this.$el?.querySelector('[data-freshdesk-composer]') ?? null;
    },
    // The composer opens at its To field, the way Freshdesk does — the close
    // row and the Reply/Note tabs sit above it and are scrolled up to. A
    // private note has no mail fields, so there the composer's own top is it.
    composerAnchorElement() {
      const composer = this.composerElement();
      // Phones: the close button and Reply/Note switch sit on the reply box's
      // own top bar, so that bar - not the To field below it - leads the screen.
      if (this.isMobile) {
        return composer?.querySelector('.reply-box') ?? composer ?? null;
      }
      return (
        composer?.querySelector('[data-freshdesk-mail-head]') ??
        composer ??
        null
      );
    },
    // Size the writing area so that everything from the anchor down — mail
    // fields, editor, toolbar, send row — is exactly one screenful. That is
    // also what makes the anchor reachable at the very top of the panel: the
    // composer ends up a screen tall below it, so the scroll has somewhere to
    // go.
    expandComposerToFill() {
      const panel = this.conversationPanel;
      const anchor = this.composerAnchorElement();
      const wrapper = this.resizableEditorWrapperRef?.$el;
      const editor = wrapper?.querySelector('.ProseMirror-woot-style');
      if (!panel || !anchor || !editor) return;

      // How much the composer currently takes up from the anchor down, against
      // the one screenful it should take up. Moving the writing area by the
      // difference needs no account of what the chrome around it is made of,
      // and settles by itself when run again.
      //
      // Measured to the bottom of the wrapper, never the list item: that
      // carries a min-height to keep the thread from peeking in underneath, so
      // it reports space the composer is not really using and would leave the
      // send row below the fold.
      const occupied =
        wrapper.getBoundingClientRect().bottom -
        anchor.getBoundingClientRect().top;

      this.resizableEditorWrapperRef.setEditorHeight(
        editor.offsetHeight + (this.composerViewportHeight() - occupied)
      );
    },
    // The screenful the composer should fill. On phones the on-screen keyboard
    // covers the bottom of the panel without shrinking it, which would leave
    // the send row hidden under the keys, so there it is only the part of the
    // panel that is actually visible.
    composerViewportHeight() {
      const panel = this.conversationPanel;
      const viewport = window.visualViewport;
      if (!this.isMobile || !viewport) return panel.clientHeight;

      const visibleBottom = viewport.offsetTop + viewport.height;
      return Math.min(
        panel.clientHeight,
        visibleBottom - panel.getBoundingClientRect().top
      );
    },
    // Revealing Cc or Bcc, or a validation error appearing under one, grows the
    // mail fields and would push the send row off the bottom of the screen.
    // Watching them keeps the writing area fitted to whatever is left. Only the
    // fields are watched, never the editor, so resizing it cannot feed back.
    observeComposerChrome() {
      this.stopObservingComposerChrome();
      // The keyboard opening or closing on a phone changes what is visible.
      if (this.isMobile) {
        window.visualViewport?.addEventListener(
          'resize',
          this.expandComposerToFill
        );
      }
      // Deliberately the mail fields themselves, not composerAnchorElement's
      // fallback to the whole composer — that contains the editor, so resizing
      // it would retrigger the observer.
      const mailHead = this.composerElement()?.querySelector(
        '[data-freshdesk-mail-head]'
      );
      if (!mailHead) return;

      this.composerChromeObserver = new ResizeObserver(() =>
        this.expandComposerToFill()
      );
      this.composerChromeObserver.observe(mailHead);
    },
    stopObservingComposerChrome() {
      this.composerChromeObserver?.disconnect();
      this.composerChromeObserver = null;
      window.visualViewport?.removeEventListener(
        'resize',
        this.expandComposerToFill
      );
    },
    // Puts the To field at the top of the panel, leaving the close row, the
    // Reply/Note tabs and the conversation above it to scroll up to.
    scrollToComposer() {
      const panel = this.conversationPanel;
      const anchor = this.composerAnchorElement();
      if (!panel || !anchor) return;

      this.isProgrammaticScroll = true;
      requestAnimationFrame(() => {
        panel.scrollTo({
          top: calculateTopAlignedScrollTop({
            currentScrollTop: panel.scrollTop,
            elementTop: anchor.getBoundingClientRect().top,
            panelTop: panel.getBoundingClientRect().top,
          }),
          behavior: 'smooth',
        });
      });
    },
    // A deep link to a specific message (?messageId=) owns the scroll
    // position — SCROLL_TO_MESSAGE handles that one.
    queueScrollToLatestMessage() {
      if (this.$route.query.messageId) return;
      this.$nextTick(() => {
        this.scrollToLatestMessage();
        // Images and embedded content resolve their height a frame or two
        // late, so re-align rather than landing short of the message.
        requestAnimationFrame(() => {
          this.scrollToLatestMessage();
          setTimeout(() => this.scrollToLatestMessage(), 80);
        });
      });
    },
    setScrollParams() {
      this.heightBeforeLoad = this.conversationPanel.scrollHeight;
      this.scrollTopBeforeLoad = this.conversationPanel.scrollTop;
    },

    async fetchPreviousMessages(scrollTop = 0) {
      this.setScrollParams();
      const wasAtTop = scrollTop <= 1;
      const shouldLoadMoreMessages =
        this.currentChat.dataFetched === true &&
        !this.listLoadingStatus &&
        !this.isLoadingPrevious;

      if (
        scrollTop < 100 &&
        !this.isLoadingPrevious &&
        shouldLoadMoreMessages
      ) {
        this.isLoadingPrevious = true;
        try {
          await this.$store.dispatch('fetchPreviousMessages', {
            conversationId: this.currentChat.id,
            before: this.currentChat.messages[0].id,
          });
          await new Promise(resolve => {
            this.$nextTick(resolve);
          });
          const heightDifference =
            this.conversationPanel.scrollHeight - this.heightBeforeLoad;
          this.conversationPanel.scrollTop = wasAtTop
            ? 0
            : this.scrollTopBeforeLoad + heightDifference;
          this.setScrollParams();
        } catch (error) {
          // Ignore Error
        } finally {
          this.isLoadingPrevious = false;
        }
      }
    },

    handleScroll(e) {
      if (this.isProgrammaticScroll) {
        // Reset the flag
        this.isProgrammaticScroll = false;
        this.hasUserScrolled = false;
      } else {
        this.hasUserScrolled = true;
      }
      emitter.emit(BUS_EVENTS.ON_MESSAGE_LIST_SCROLL);
      this.fetchPreviousMessages(e.target.scrollTop);
    },

    makeMessagesRead() {
      this.$store.dispatch('markMessagesRead', { id: this.currentChat.id });
    },
    async handleMessageRetry(message) {
      if (!message) return;
      const payload = useSnakeCase(message);
      await this.$store.dispatch('sendMessageWithData', payload);
    },
    toggleReplyEditorSize() {
      this.resizableEditorWrapperRef?.toggleEditorExpand?.();
    },
    resetReplyEditorHeight() {
      this.resizableEditorWrapperRef?.resetEditorHeight?.();
    },
  },
};
</script>

<template>
  <div
    ref="messagesViewRef"
    class="flex flex-col justify-between flex-grow h-full min-w-0 m-0 bg-fd-surface"
  >
    <div ref="topBannerRef">
      <Banner
        v-if="!currentChat.can_reply"
        color-scheme="alert"
        class="mx-2 mt-2 overflow-hidden rounded-lg"
        :banner-message="replyWindowBannerMessage"
        :href-link="replyWindowLink"
        :href-link-text="replyWindowLinkText"
      />
      <Banner
        v-else-if="hasDuplicateInstagramInbox"
        color-scheme="alert"
        class="mx-2 mt-2 overflow-hidden rounded-lg"
        :banner-message="$t('CONVERSATION.OLD_INSTAGRAM_INBOX_REPLY_BANNER')"
      />
    </div>
    <MessageList
      ref="conversationPanelRef"
      class="conversation-panel flex-shrink flex-grow basis-px flex flex-col overflow-y-auto relative h-full m-0 bg-fd-surface px-[var(--conv-gutter)] pb-4 pt-4 scroll-pt-4 [--conv-gutter:clamp(0.75rem,1.4vw,1.25rem)]"
      :current-user-id="currentUserId"
      :first-unread-id="unReadMessages[0]?.id"
      :is-an-email-channel="isAnEmailChannel"
      :inbox-supports-reply-to="inboxSupportsReplyTo"
      :messages="getMessages"
      @retry="handleMessageRetry"
    >
      <template #beforeAll>
        <transition name="slide-up">
          <!-- Email/ticket threads start at the top (Freshdesk); chat threads
               keep the `first:mt-auto` trick that bottom-aligns messages.
               Voice tickets read like an email/ticket thread too - the call
               summary is a standalone record, not a live back-and-forth - so
               they're excluded from the bottom-anchor trick as well. -->
          <!-- eslint-disable-next-line vue/require-toggle-inside-transition -->
          <li
            v-if="shouldShowSpinner || !isAnEmailChannel"
            class="flex flex-shrink-0 flex-grow-0 items-center justify-center max-w-full mt-0 mr-0 mb-1 ml-0 relative last:mb-0"
            :class="[
              shouldShowSpinner ? 'min-h-[4rem]' : 'min-h-0',
              {
                'flex-auto first:mt-auto':
                  !isAnEmailChannel && !isVoiceCallConversation,
              },
            ]"
          >
            <Spinner v-if="shouldShowSpinner" class="text-n-brand" />
          </li>
        </transition>
      </template>
      <template #unreadBadge>
        <li
          v-show="unreadMessageCount != 0"
          class="list-none flex justify-center items-center"
        >
          <span
            class="shadow-lg rounded-full bg-n-brand text-white text-xs font-medium my-2.5 mx-auto px-2.5 py-1.5"
          >
            {{ unreadMessageLabel }}
          </span>
        </li>
      </template>
      <template #after>
        <ConversationLabelSuggestion
          v-if="shouldShowLabelSuggestions"
          :suggested-labels="labelSuggestions"
          :chat-labels="currentChat.labels"
          :conversation-id="currentChat.id"
        />
        <li
          v-show="composerOpen"
          data-freshdesk-composer
          class="min-h-full list-none border-t border-n-weak bg-fd-surface"
        >
          <div
            class="flex items-center justify-end bg-fd-surface px-3 pt-3 max-md:hidden"
          >
            <button
              type="button"
              class="flex items-center gap-1 rounded px-1.5 py-0.5 text-xs text-fd-muted hover:bg-n-slate-3 hover:text-fd-text"
              :title="$t('CHAT_LIST.FRESHDESK_DETAIL.CLOSE_COMPOSER')"
              @click="onCloseComposer"
            >
              <span class="i-lucide-x size-3.5" />
              {{ $t('CHAT_LIST.FRESHDESK_DETAIL.CLOSE_COMPOSER') }}
            </button>
          </div>
          <ResizableEditorWrapper
            ref="resizableEditorWrapperRef"
            :container-height="Math.max(0, containerHeight - topBannerHeight)"
          >
            <ReplyBox
              ref="replyBoxRef"
              @toggle-editor-size="toggleReplyEditorSize"
              @close="onCloseComposer"
              @sent="composerOpen = false"
            />
          </ResizableEditorWrapper>
        </li>
        <li
          v-show="!composerOpen"
          class="list-none pl-0 pr-3 pb-2 pt-2 max-md:pl-3"
        >
          <AiPromptPanel
            v-if="aiPromptOpen && aiDraftAvailable"
            :key="currentChat.id"
            class="mb-2 md:ms-10"
            @close="aiPromptOpen = false"
          />
          <!-- Phones: a messaging-app reply bar - one big field that starts
               a reply, with the other ways to respond as equal pills. -->
          <div class="flex flex-col gap-2 md:hidden">
            <div
              class="flex h-12 cursor-text items-center gap-2 rounded-full border border-fd-border bg-fd-surface pe-1 ps-4 shadow-sm"
              @click="startCompose('REPLY')"
            >
              <span class="flex-1 truncate text-base text-fd-muted">
                {{ $t('CONVERSATION.FOOTER.MOBILE_MSG_INPUT') }}
              </span>
              <button
                type="button"
                class="grid size-10 shrink-0 place-content-center rounded-full bg-fd-primary text-white"
                :aria-label="$t('CHAT_LIST.FRESHDESK_DETAIL.REPLY')"
                @click.stop="startCompose('REPLY')"
              >
                <span class="i-lucide-send size-5" />
              </button>
            </div>
            <div class="flex gap-2">
              <button
                type="button"
                class="inline-flex h-10 items-center justify-center gap-1 rounded-full bg-n-slate-3 text-sm font-medium text-fd-text active:bg-n-slate-4"
                :class="
                  isAWebWidgetInbox ? 'w-10 shrink-0' : 'min-w-0 flex-auto px-2'
                "
                :aria-label="$t('CHAT_LIST.FRESHDESK_DETAIL.NOTE')"
                @click="startCompose('NOTE')"
              >
                <span
                  class="i-lucide-file-text size-4 shrink-0 text-fd-muted"
                />
                <span v-if="!isAWebWidgetInbox" class="truncate">
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.NOTE') }}
                </span>
              </button>
              <button
                type="button"
                class="grid size-10 shrink-0 place-content-center rounded-full bg-n-slate-3 text-fd-muted active:bg-n-slate-4"
                :aria-label="$t('CHAT_LIST.FRESHDESK_DETAIL.FORWARD')"
                @click="startCompose('FORWARD')"
              >
                <span class="i-lucide-forward size-5" />
              </button>
              <button
                v-if="aiDraftAvailable"
                type="button"
                class="ml-1 inline-flex items-center rounded-md border border-fd-border bg-fd-surface font-semibold text-fd-primary hover:bg-fd-blueSoft disabled:opacity-60 h-10 min-w-0 flex-auto justify-center gap-1 px-2 text-xs"
                :disabled="aiDraftRunning"
                :aria-busy="aiDraftRunning"
                @click="startAiDraft"
              >
                <span
                  :class="
                    aiDraftSpinning
                      ? 'i-lucide-loader-2 animate-spin'
                      : 'i-lucide-sparkles'
                  "
                  class="size-3.5 shrink-0"
                />
                <span class="truncate">
                  {{
                    $t(
                      aiDraftSpinning
                        ? 'CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.RUNNING'
                        : 'CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.BUTTON'
                    )
                  }}
                </span>
              </button>
              <button
                v-if="aiDraftAvailable"
                type="button"
                class="grid size-10 shrink-0 place-content-center rounded-full bg-n-slate-3 text-fd-primary active:bg-n-slate-4"
                :aria-label="$t('CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.PROMPT')"
                :aria-expanded="aiPromptOpen"
                @click="aiPromptOpen = !aiPromptOpen"
              >
                <span
                  :class="
                    aiPromptSpinning
                      ? 'i-lucide-loader-2 animate-spin'
                      : 'i-lucide-bot-message-square'
                  "
                  class="size-5"
                />
              </button>
              <button
                v-if="isAWebWidgetInbox"
                type="button"
                class="grid size-10 shrink-0 place-content-center rounded-full"
                :class="
                  chatAgentStopped
                    ? 'bg-fd-primary text-white'
                    : 'bg-n-ruby-3 text-n-ruby-11 active:bg-n-ruby-4'
                "
                :aria-label="chatAgentTitle"
                @click="toggleChatAgent"
              >
                <span
                  :class="
                    chatAgentStopped ? 'i-lucide-play' : 'i-lucide-square'
                  "
                  class="size-5"
                />
              </button>
              <button
                v-if="canSendAsEmail"
                type="button"
                class="inline-flex h-10 items-center justify-center gap-1.5 rounded-full bg-n-slate-3 text-sm font-medium text-fd-text active:bg-n-slate-4"
                :class="
                  isAWebWidgetInbox ? 'w-10 shrink-0' : 'min-w-0 flex-auto px-3'
                "
                :aria-label="$t('CHAT_LIST.FRESHDESK_DETAIL.SEND_EMAIL.BUTTON')"
                @click="openSendAsEmailDialog"
              >
                <span
                  class="i-lucide-send-horizontal size-4 shrink-0 text-fd-muted"
                />
                <span v-if="!isAWebWidgetInbox" class="truncate">
                  {{
                    $t('CHAT_LIST.FRESHDESK_DETAIL.SEND_EMAIL.MOBILE_BUTTON')
                  }}
                </span>
              </button>
            </div>
          </div>
          <div class="flex items-start gap-2 max-md:hidden">
            <span
              class="mt-0.5 grid size-8 shrink-0 place-content-center rounded-full bg-[#e9ddff] text-xs font-semibold text-[#6e55c9]"
            >
              {{ composerAvatarInitial }}
            </span>
            <div
              class="min-w-0 flex-1 rounded-lg border border-fd-border bg-fd-surface"
            >
              <div
                class="flex items-center gap-1 border-b border-fd-border px-2 py-1.5"
              >
                <button
                  type="button"
                  class="inline-flex h-7 items-center gap-1.5 rounded-md bg-fd-blueSoft px-2.5 text-xs font-semibold text-fd-blue"
                  @click="startCompose('REPLY')"
                >
                  <span class="i-lucide-mail size-3.5" />
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.REPLY') }}
                </button>
                <button
                  type="button"
                  class="inline-flex h-7 items-center gap-1.5 rounded-md px-2.5 text-xs font-medium text-fd-muted hover:bg-n-slate-2 hover:text-fd-text"
                  @click="startCompose('NOTE')"
                >
                  <span class="i-lucide-file-text size-3.5" />
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.NOTE') }}
                </button>
                <button
                  type="button"
                  class="inline-flex h-7 items-center gap-1.5 rounded-md px-2.5 text-xs font-medium text-fd-muted hover:bg-n-slate-2 hover:text-fd-text"
                  @click="startCompose('FORWARD')"
                >
                  <span class="i-lucide-forward size-3.5" />
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.FORWARD') }}
                </button>
                <button
                  v-if="aiDraftAvailable"
                  type="button"
                  class="ml-1 inline-flex h-7 items-center gap-1.5 rounded-md border border-fd-border bg-fd-surface px-2.5 text-xs font-semibold text-fd-primary shadow-sm hover:bg-fd-blueSoft disabled:opacity-60"
                  :disabled="aiDraftRunning"
                  :aria-busy="aiDraftRunning"
                  @click="startAiDraft"
                >
                  <span
                    :class="
                      aiDraftSpinning
                        ? 'i-lucide-loader-2 animate-spin'
                        : 'i-lucide-sparkles'
                    "
                    class="size-3.5"
                  />
                  {{
                    $t(
                      aiDraftSpinning
                        ? 'CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.RUNNING'
                        : 'CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.BUTTON'
                    )
                  }}
                </button>
                <button
                  v-if="aiDraftAvailable"
                  type="button"
                  class="inline-flex h-7 items-center gap-1.5 rounded-md border border-fd-border bg-fd-surface px-2.5 text-xs font-semibold text-fd-primary shadow-sm hover:bg-fd-blueSoft"
                  :aria-expanded="aiPromptOpen"
                  @click="aiPromptOpen = !aiPromptOpen"
                >
                  <span
                    :class="
                      aiPromptSpinning
                        ? 'i-lucide-loader-2 animate-spin'
                        : 'i-lucide-bot-message-square'
                    "
                    class="size-3.5"
                  />
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.AI_DRAFT.PROMPT') }}
                </button>
                <button
                  v-if="isAWebWidgetInbox"
                  type="button"
                  class="inline-flex h-7 items-center gap-1.5 rounded-md border px-2.5 text-xs font-semibold shadow-sm"
                  :class="
                    chatAgentStopped
                      ? 'border-fd-primary bg-fd-primary text-white hover:opacity-90'
                      : 'border-n-ruby-6 bg-n-ruby-3 text-n-ruby-11 hover:bg-n-ruby-4'
                  "
                  :title="chatAgentTitle"
                  @click="toggleChatAgent"
                >
                  <span
                    :class="
                      chatAgentStopped ? 'i-lucide-play' : 'i-lucide-square'
                    "
                    class="size-3.5"
                  />
                  {{ chatAgentLabel }}
                </button>
                <button
                  v-if="canSendAsEmail"
                  type="button"
                  class="inline-flex h-7 items-center gap-1.5 rounded-md px-2.5 text-xs font-medium text-fd-muted hover:bg-n-slate-2 hover:text-fd-text"
                  @click="openSendAsEmailDialog"
                >
                  <span class="i-lucide-send-horizontal size-3.5" />
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.SEND_EMAIL.BUTTON') }}
                </button>
              </div>
              <div
                class="flex cursor-text items-center gap-2 px-3 py-2.5"
                @click="startCompose('REPLY')"
              >
                <span class="flex-1 truncate text-sm text-fd-muted">
                  {{ $t('CHAT_LIST.FRESHDESK_DETAIL.COMPOSER_PLACEHOLDER') }}
                </span>
                <button
                  type="button"
                  class="grid size-8 shrink-0 place-content-center rounded-md bg-fd-primary text-white hover:opacity-90"
                  @click.stop="startCompose('REPLY')"
                >
                  <span class="i-lucide-send size-4" />
                </button>
              </div>
            </div>
          </div>
        </li>
      </template>
    </MessageList>
    <div class="flex relative flex-col border-t border-fd-border bg-fd-surface">
      <div
        v-if="isAnyoneTyping"
        class="absolute flex items-center w-full h-0 -top-7"
      >
        <div
          class="flex py-2 pr-4 pl-5 shadow-md rounded-full bg-white dark:bg-n-solid-3 text-n-slate-11 text-xs font-semibold my-2.5 mx-auto"
        >
          {{ typingUserNames }}
          <img
            class="w-6 ltr:ml-2 rtl:mr-2"
            src="assets/images/typing.gif"
            alt="Someone is typing"
          />
        </div>
      </div>
    </div>
    <SendAsEmailDialog
      ref="sendAsEmailDialogRef"
      :chat="currentChat"
      @switched="onSwitchedToEmail"
    />
  </div>
</template>
