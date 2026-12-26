import wx from 'wx';

const KEY_ASR_INBOX = 'pitchhud_asr_inbox';

export default {
  ready: false,

  onOpen(event) {
    event.waitUntil(this.ensureReady());
  },

  async ensureReady() {
    if (this.ready) return;
    try {
      const { LanguageModel } = await import('language-model');
      const status = await LanguageModel.availability();
      this.lmAvailable = status === 'available';
    } catch (e) {
      this.lmAvailable = false;
    }
    this.ready = true;
  },

  // [未确认/无运行时依据] 语音转写回调占位
  // AgentWorkerOptions 运行时事实只有 onOpen，AgentWorkerGlobalScope 不派发 transcription 事件。
  // query_aiui_capability('onTranscription') 返回无匹配。
  // 此方法保留为占位但运行时不会调用它。
  // 模拟器语音面板文本的实际派发路径为 App 级 onVoiceWakeup（app.js 已实现）。
};
