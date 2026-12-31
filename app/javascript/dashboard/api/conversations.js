/* global axios */
import ApiClient from './ApiClient';

class ConversationApi extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  getLabels(conversationID) {
    return axios.get(`${this.url}/${conversationID}/labels`);
  }

  updateLabels(conversationID, labels) {
    return axios.post(`${this.url}/${conversationID}/labels`, { labels });
  }

  getAiDraft(conversationId) {
    return axios.get(`${this.url}/${conversationId}/ai_draft`);
  }

  startAiDraft(conversationId) {
    return axios.post(`${this.url}/${conversationId}/ai_draft`);
  }

  promptAiAgent(conversationId, prompt, files = []) {
    const payload = new FormData();
    payload.append('prompt', prompt);
    files.forEach(file => payload.append('files[]', file));
    return axios.post(`${this.url}/${conversationId}/ai_draft/prompt`, payload);
  }

  reviseAiDraft(conversationId, noteId, version, feedback) {
    return axios.post(`${this.url}/${conversationId}/ai_draft/revise`, {
      note_id: noteId,
      version,
      feedback,
    });
  }

  sendAiDraft(conversationId, noteId, version) {
    return axios.post(`${this.url}/${conversationId}/ai_draft/send_reply`, {
      note_id: noteId,
      version,
      confirmed: true,
    });
  }

  checkProductionUpload(conversationId, payload) {
    return axios.post(
      `${this.url}/${conversationId}/production_upload/check`,
      payload
    );
  }

  startProductionUpload(conversationId, payload) {
    return axios.post(
      `${this.url}/${conversationId}/production_upload`,
      payload
    );
  }

  getUnreadCounts() {
    return axios.get(`${this.url}/unread_counts`);
  }
}

export default new ConversationApi();
