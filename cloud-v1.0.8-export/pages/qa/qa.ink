<script def>
{
  "navigationBarTitleText": "Q&A 救场"
}
</script>

<script setup>
import wx from 'wx';
import { pageTitles, hintTexts, boundaryTexts, qaMenuItems } from '../../config/brand.js';
import { raceTimeout, isUsableQuestion } from '../../utils/guards.js';
import { getQA, saveQA, getCurrentCardTitle, getAsrInbox, clearAsrInbox } from '../../utils/storage.js';
import { isPhantomKey, armPhantomGuard, shouldDedupDirection, shouldDedupAction, moveSelection } from '../../utils/keys.js';

var LISTEN_TIMEOUT_MS = 15000;
var GENERATE_TIMEOUT_MS = 4500;
var RESTART_INTERVAL_MS = 1500;
var RESTART_MAX_ATTEMPTS = 10;

// 唤醒词列表 — 这些 keyword 本身不是有效提问
// 大小写不敏感、去空格标点后比对
var WAKEUP_KEYWORDS = ['leqi', '乐奇', 'hirokid', 'heyrokid', 'rokid', 'clickaiassist'];

// 去空格标点转小写后比对
function _normalizeKeyword(text) {
  if (!text) return '';
  return text.toLowerCase().replace(/[\s\.,!?'"\-_]/g, '');
}

// 检查文本是否为唤醒词本身
function _isWakeupOnly(text) {
  var normalized = _normalizeKeyword(text);
  if (!normalized) return true;
  for (var i = 0; i < WAKEUP_KEYWORDS.length; i++) {
    if (normalized === WAKEUP_KEYWORDS[i]) return true;
  }
  return false;
}

// 降级预设骨架卡（LanguageModel 不可用 / 超时 / JSON 解析失败时使用）
var FALLBACK_SKELETON = {
  question_captured: '',
  stance: '直接回应提问，给出明确立场',
  points: [
    '核心观点：直接回答提问的关键结论',
    '支撑依据：从当前提纲内容提取相关论据',
    '行动建议：下一步可深入的方向或数据',
  ],
  closing_hook: '以上是我的初步看法，欢迎进一步探讨。',
};

// LanguageModel 系统提示：严格 JSON 输出
var SYSTEM_PROMPT = '你是演讲救场助手。根据提问和当前提纲上下文，生成结构化骨架回答。'
  + '严格输出 JSON，格式为 {"question_captured":"对问题的简述","stance":"一句话立场","points":["要点1","要点2","要点3"],"closing_hook":"收尾钩子"}。'
  + 'points 必须是恰好 3 个字符串的数组，每个要点不超过 50 字。'
  + '只输出 JSON，不要输出任何其他文字。';

export default {
  data: {
    state: 'ready',
    errMsg: '',
    cardTitle: '',
    question: '',
    interimText: '',
    stance: '',
    skeleton: [],
    closingHook: '',
    isFallback: false,
    history: [],
    historyIdx: 0,
    historyItem: null,
    boundaryMsg: '',
    notice: '',
    menuOpen: false,
    menuIdx: 0,
    menuItems: qaMenuItems,
    hintReady: hintTexts.qaReady,
    hintEmpty: hintTexts.qaEmpty,
    hintListening: hintTexts.qaListening,
    hintGenerating: hintTexts.qaGenerating,
    hintAnswered: hintTexts.qaAnswered,
    hintError: hintTexts.qaError,
    noHistoryMsg: boundaryTexts.noHistory,
  },

  onLoad(options) {
    armPhantomGuard(this);
    // 来源路由：prompter=提词菜单进来（继续提词 navigateBack 回原卡）；
    // home=首页进来（继续提词 redirectTo 提词页，回首页 delta=1）
    this._from = (options && options.from) || 'prompter';
    try {
      this.enableWorldAwareness();
      console.log('[PitchHUD][ASR] enableWorldAwareness called');
    } catch (e) {
      console.log('[PitchHUD][ASR] enableWorldAwareness failed:', e.message || e);
    }
    this._loadContext();
  },

  onShow() {
    armPhantomGuard(this);
    // 生成/听题中被 onShow 打断会把状态重置成 ready/empty 并清掉生成结果，只在空闲态刷新上下文
    if (this.data.state !== 'generating' && this.data.state !== 'listening') {
      this._loadContext();
    }
    this._checkInbox();
  },

  onHide() {
    this._cleanupListenTimer();
    this._cleanupGenerateTimer();
    this._cleanupInboxPoller();
    this._cleanupRestartTimer();
    this._abortRecognition();
    this._cleanupWxSpeech();
    if (this._lmSession) {
      try { this._lmSession.destroy(); } catch (e) {}
      this._lmSession = null;
    }
  },

  onUnload() {
    this._cleanupListenTimer();
    this._cleanupGenerateTimer();
    this._cleanupInboxPoller();
    this._cleanupRestartTimer();
    this._abortRecognition();
    this._cleanupWxSpeech();
    if (this._lmSession) {
      try { this._lmSession.destroy(); } catch (e) {}
      this._lmSession = null;
    }
  },

  onVoiceWakeup(event) {
    var raw = '';
    if (event) {
      raw = event.keyword || event.text || event.transcript || '';
      if (!raw && event.detail) {
        raw = event.detail.keyword || event.detail.text || event.detail.transcript || '';
      }
    }

    var fieldNames = [];
    if (event) {
      if (event.keyword) fieldNames.push('keyword');
      if (event.text) fieldNames.push('text');
      if (event.transcript) fieldNames.push('transcript');
      if (event.detail) fieldNames.push('detail');
    }
    console.log('[PitchHUD][ASR] onVoiceWakeup fields:', fieldNames.join(','), 'rawLen:', (raw || '').length);

    if (!raw || !raw.trim()) {
      console.log('[PitchHUD][ASR] onVoiceWakeup: empty keyword, entering listening wait');
      var st0 = this.data.state;
      if (st0 === 'ready' || st0 === 'empty' || st0 === 'error' || st0 === 'answered') {
        this.startListening();
      } else if (st0 === 'listening') {
        // 已在 listening — 重置重启计数并立即尝试 start() 一次
        this._restartAttempts = 0;
        this._tryRestart();
      }
      return;
    }

    var text = raw.trim();

    if (_isWakeupOnly(text)) {
      console.log('[PitchHUD][ASR] onVoiceWakeup: wakeup keyword only, entering listening wait');
      var st1 = this.data.state;
      if (st1 === 'ready' || st1 === 'empty' || st1 === 'error' || st1 === 'answered') {
        this.startListening();
      } else if (st1 === 'listening') {
        // 唤醒词 — 重置重启计数并立即尝试 start() 一次
        this._restartAttempts = 0;
        this._tryRestart();
      }
      return;
    }

    // 有效 transcript
    var st = this.data.state;
    console.log('[PitchHUD][ASR] onVoiceWakeup: valid transcript, len:', text.length, 'state:', st);
    this._consumeTranscript(text, 'onVoiceWakeup');
  },

  _loadContext() {
    var title = getCurrentCardTitle();
    var history = getQA();
    if (history.length > 0) {
      this.setData({
        cardTitle: title,
        history: history,
        historyIdx: 0,
        historyItem: history[0],
        state: 'ready',
        boundaryMsg: '',
        menuOpen: false,
      });
    } else {
      this.setData({
        cardTitle: title,
        history: [],
        historyIdx: 0,
        historyItem: null,
        state: 'empty',
        boundaryMsg: '',
        menuOpen: false,
      });
    }
  },

  _cleanupListenTimer() {
    if (this._listenTimer) {
      clearTimeout(this._listenTimer);
      this._listenTimer = null;
    }
  },

  _cleanupGenerateTimer() {
    if (this._generateTimer) {
      clearTimeout(this._generateTimer);
      this._generateTimer = null;
    }
  },

  _cleanupInboxPoller() {
    if (this._inboxPoller) {
      clearInterval(this._inboxPoller);
      this._inboxPoller = null;
    }
  },

  // 清理持续重启定时器
  _cleanupRestartTimer() {
    if (this._restartTimer) {
      clearTimeout(this._restartTimer);
      this._restartTimer = null;
    }
  },

  // 清理 wx.speech 识别（无可用的 stop 方法，只标记停止接收结果）
  _cleanupWxSpeech() {
    this._wxSpeechActive = false;
  },

  _checkInbox() {
    var inbox = getAsrInbox();
    if (!inbox || !inbox.id || inbox.id === this._lastInboxId) return;
    if (!inbox.text || !inbox.text.trim()) return;
    this._lastInboxId = inbox.id;
    console.log('[PitchHUD][ASR] _checkInbox consumed, len:', inbox.text.length, 'id:', inbox.id);
    var st = this.data.state;
    if (st === 'ready' || st === 'empty' || st === 'answered') {
      this._consumeTranscript(inbox.text, 'inbox');
    }
  },

  _startInboxPoller() {
    var self = this;
    this._cleanupInboxPoller();
    this._inboxPoller = setInterval(function () {
      if (self.data.state !== 'listening') {
        self._cleanupInboxPoller();
        return;
      }
      var inbox = getAsrInbox();
      if (!inbox || !inbox.id || inbox.id === self._lastInboxId) return;
      if (!inbox.text || !inbox.text.trim()) return;
      self._lastInboxId = inbox.id;
      console.log('[PitchHUD][ASR] _pollInbox consumed, len:', inbox.text.length, 'id:', inbox.id);
      self._consumeTranscript(inbox.text, 'pollInbox');
    }, 500);
  },

  // 统一的 transcript 消费入口 — 防重复生成
  // 从 onVoiceWakeup / onresult / wx.speech success / inbox 轮询 / Enter 兜底 调用
  _consumeTranscript(text, source) {
    if (!isUsableQuestion(text)) {
      console.log('[PitchHUD][ASR] _consumeTranscript ignored unusable text, source:', source);
      return;
    }
    if (this._generating) {
      // 生成中收到新文本 — 替换当前生成
      if (this._lmSession) {
        try { this._lmSession.destroy(); } catch (e) {}
        this._lmSession = null;
      }
      this._generating = false;
      console.log('[PitchHUD][ASR] _consumeTranscript replacing generation, source:', source, 'len:', text.length);
      this.setData({ question: text });
      this.generateSkeleton(text);
      return;
    }

    var st = this.data.state;
    if (st === 'listening') {
      this._cleanupListenTimer();
      this._cleanupInboxPoller();
      this._cleanupRestartTimer();
      this._stopRecognition();
      this._cleanupWxSpeech();
      console.log('[PitchHUD][ASR] _consumeTranscript from listening, source:', source);
      this.setData({ state: 'generating', question: text, interimText: '' });
      this.generateSkeleton(text);
      return;
    }

    if (st === 'ready' || st === 'empty' || st === 'error' || st === 'answered') {
      this._cleanupListenTimer();
      this._cleanupRestartTimer();
      this._abortRecognition();
      this._cleanupWxSpeech();
      console.log('[PitchHUD][ASR] _consumeTranscript from', st, 'source:', source);
      this.setData({ state: 'generating', question: text, interimText: '', errMsg: '' });
      this.generateSkeleton(text);
      return;
    }

    // generating 态已在上面处理，其他态忽略
    console.log('[PitchHUD][ASR] _consumeTranscript ignored, state:', st, 'source:', source);
  },

  _stopRecognition() {
    if (this._recognition) {
      try { this._recognition.stop(); } catch (e) {}
    }
  },

  _abortRecognition() {
    if (this._recognition) {
      try { this._recognition.abort(); } catch (e) {}
      this._recognition = null;
    }
  },

  // 持续重启：onend 后间隔 1500ms 再 start()，只要 _waitingInjection=true 且在 15s 听题窗口内就持续重试
  _tryRestart() {
    var self = this;
    this._cleanupRestartTimer();
    if (!self._waitingInjection) return;
    if (self.data.state !== 'listening') return;
    if (!self._recognition) return;

    self._restartAttempts = (self._restartAttempts || 0) + 1;
    if (self._restartAttempts > RESTART_MAX_ATTEMPTS) {
      // 超过上限 — 保持实例引用不丢弃，不再重试
      // 模拟器可能在此状态下仍能通过 host 内部机制注入 onresult
      console.log('[PitchHUD][ASR] restart attempts exhausted (' + RESTART_MAX_ATTEMPTS + '), keeping instance');
      return;
    }

    self._restartTimer = setTimeout(function () {
      if (self.data.state !== 'listening') return;
      if (!self._recognition) return;
      if (!self._waitingInjection) return;
      try {
        self._recognition.start();
        console.log('[PitchHUD][ASR] restart attempt', self._restartAttempts, 'succeeded');
      } catch (e) {
        console.log('[PitchHUD][ASR] restart attempt', self._restartAttempts, 'failed:', e.message || e);
        // start() 失败会再次触发 onerror→onend→_tryRestart，形成持续重启链
      }
    }, RESTART_INTERVAL_MS);
  },

  // 并行路径：wx.speech.startRecognition（回调式）
  // 运行时事实：wx.speech.startRecognition(options) success(res: RecognitionResult)
  // RecognitionResult 有 result: string, transcript: string, isFinal: boolean
  _startWxSpeech() {
    var self = this;
    this._wxSpeechActive = true;

    try {
      console.log('[PitchHUD][ASR] wx.speech.startRecognition called');
      wx.speech.startRecognition({
        lang: 'zh-CN',
        interimResults: false,
        maxAlternatives: 1,
        success: function (res) {
          if (!self._wxSpeechActive) return;
          if (self.data.state !== 'listening') return;

          // 兼容 res.result / res.transcript 字段提取
          var text = '';
          var fieldUsed = '';
          if (res) {
            if (res.result && res.result.trim()) {
              text = res.result.trim();
              fieldUsed = 'result';
            } else if (res.transcript && res.transcript.trim()) {
              text = res.transcript.trim();
              fieldUsed = 'transcript';
            }
          }

          console.log('[PitchHUD][ASR] wx.speech success, field:', fieldUsed, 'len:', text.length);

          if (!text) {
            console.log('[PitchHUD][ASR] wx.speech success: empty text, ignoring');
            return;
          }

          if (_isWakeupOnly(text)) {
            console.log('[PitchHUD][ASR] wx.speech success: wakeup keyword only, ignoring');
            return;
          }

          // 有效文本 — 消费并生成
          self._consumeTranscript(text, 'wx.speech');
        },
        fail: function (err) {
          if (!self._wxSpeechActive) return;
          var errMsg = (err && err.errMsg) || (err && err.message) || 'unknown';
          console.log('[PitchHUD][ASR] wx.speech fail:', errMsg);
          // fail 不进 error 态，只打日志
        },
      });
    } catch (e) {
      console.log('[PitchHUD][ASR] wx.speech.startRecognition threw:', e.message || e);
    }
  },

  _parseSkeletonJSON(text) {
    if (!text || typeof text !== 'string') return null;
    var trimmed = text.trim();
    var jsonStart = trimmed.indexOf('{');
    var jsonEnd = trimmed.lastIndexOf('}');
    if (jsonStart === -1 || jsonEnd === -1 || jsonEnd <= jsonStart) return null;
    var jsonStr = trimmed.substring(jsonStart, jsonEnd + 1);
    var parsed = null;
    try {
      parsed = JSON.parse(jsonStr);
    } catch (e) {
      return null;
    }
    if (!parsed || typeof parsed !== 'object') return null;
    if (!Array.isArray(parsed.points) || parsed.points.length === 0) return null;
    if (parsed.stance !== undefined && typeof parsed.stance !== 'string') return null;
    if (parsed.closing_hook !== undefined && typeof parsed.closing_hook !== 'string') return null;
    return parsed;
  },

  _extractTranscript(event) {
    if (!event || !event.results) return { transcript: '', isFinal: false };
    var results = event.results;
    var finalTranscript = '';
    var interimTranscript = '';
    for (var i = 0; i < results.length; i++) {
      var r = results[i];
      if (!r || !r[0] || !r[0].transcript) continue;
      if (r.isFinal) {
        finalTranscript = r[0].transcript;
      } else {
        interimTranscript = r[0].transcript;
      }
    }
    if (finalTranscript) return { transcript: finalTranscript, isFinal: true };
    if (interimTranscript) return { transcript: interimTranscript, isFinal: false };
    return { transcript: '', isFinal: false };
  },

  onKeyDown(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    var st = this.data.state;

    if (code === 'ArrowUp' || code === 'ArrowLeft' || code === 'ArrowDown' || code === 'ArrowRight') {
      if (this.data.menuOpen) {
        if (shouldDedupDirection(this, code)) return;
        var midx = moveSelection(this.data.menuItems, this.data.menuIdx, code);
        if (midx !== this.data.menuIdx) this.setData({ menuIdx: midx });
        if (event && typeof event.preventDefault === 'function') event.preventDefault();
        return;
      }
      if (st === 'answered') {
        if (shouldDedupDirection(this, code)) return;
        if (this.data.history.length === 0) return;
        var idx = moveSelection(this.data.history, this.data.historyIdx, code);
        if (idx !== this.data.historyIdx) {
          var item = this.data.history[idx];
          this._applyHistoryItem(item, idx);
        }
      } else if (st === 'ready') {
        if (this.data.history.length === 0) {
          this.setData({ boundaryMsg: this.data.noHistoryMsg });
          if (event && typeof event.preventDefault === 'function') event.preventDefault();
          return;
        }
        if (shouldDedupDirection(this, code)) return;
        var idx2 = moveSelection(this.data.history, this.data.historyIdx, code);
        if (idx2 !== this.data.historyIdx) {
          var item2 = this.data.history[idx2];
          this._applyHistoryItem(item2, idx2);
        }
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
    }
  },

  _applyHistoryItem(item, idx) {
    this.setData({
      historyIdx: idx,
      historyItem: item,
      question: item.question || '',
      stance: item.stance || '',
      skeleton: item.skeleton || [],
      closingHook: item.closingHook || '',
      isFallback: item.isFallback || false,
      boundaryMsg: '',
    });
  },

  onKeyUp(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    var st = this.data.state;

    if (code === 'Enter' || code === 'Space') {
      if (shouldDedupAction(this)) return;
      if (this.data.menuOpen) {
        this._executeMenuItem();
      } else if (st === 'ready' || st === 'empty') {
        this.startListening();
      } else if (st === 'listening') {
        // Enter 结束听题 → stop() 优雅收尾，等 onresult(final)/onend 后再生成
        this._cleanupListenTimer();
        this._cleanupInboxPoller();
        this._cleanupRestartTimer();
        this._cleanupWxSpeech();
        this._stopRecognition();
        var self = this;
        var interim = this.data.interimText;
        setTimeout(function () {
          if (self.data.state === 'listening') {
            var q = self.data.question || interim;
            if (isUsableQuestion(q)) {
              self.setData({ state: 'generating', question: q, interimText: '', notice: '' });
              self.generateSkeleton(q);
            } else {
              // 没收到真实提问（占位文本不算）：不生成，回待听题态给中文提示
              self._waitingInjection = false;
              self.setData({
                state: self.data.history.length > 0 ? 'ready' : 'empty',
                interimText: '',
                question: '',
                notice: '没听清，再按 Enter 听题',
              });
            }
          }
        }, 500);
      } else if (st === 'answered') {
        this.setData({ state: 'ready', question: '', interimText: '', skeleton: [], stance: '', closingHook: '', isFallback: false, boundaryMsg: '' });
      } else if (st === 'error') {
        this.startListening();
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }

    if (code === 'Backspace') {
      if (this.data.menuOpen) {
        this.setData({ menuOpen: false });
      } else if (st === 'listening') {
        this._cleanupListenTimer();
        this._cleanupInboxPoller();
        this._cleanupRestartTimer();
        this._cleanupWxSpeech();
        this._abortRecognition();
        this._waitingInjection = false;
        this.setData({ state: this.data.history.length > 0 ? 'ready' : 'empty', question: '', interimText: '' });
      } else if (st === 'generating') {
        // 生成中不退页，等骨架/超时兜底出结果（最长 GENERATE_TIMEOUT_MS）
        this.setData({ notice: '生成中，请稍候' });
      } else {
        // 呼出菜单：继续提词 / 再听一题 / 回首页（修复「继续提词进二级页无内容」：
        // 旧版 QA 无继续提词入口，审核员只能 Backspace 盲退）
        this.setData({ menuOpen: true, menuIdx: 0 });
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }
  },

  _executeMenuItem() {
    var item = this.data.menuItems[this.data.menuIdx];
    this.setData({ menuOpen: false });
    if (!item) return;
    if (item.id === 'resume') {
      if (this._from === 'home') {
        // 首页→QA→提词：redirectTo 替换 QA，提词回首页不会再退回 QA
        try {
          wx.redirectTo({ url: '/pages/prompter/prompter' });
        } catch (e) {
          wx.navigateTo({ url: '/pages/prompter/prompter' });
        }
      } else {
        // 提词→QA→继续提词：退回原提词页，翻卡进度由 storage 保留，内容不空
        wx.navigateBack();
      }
    } else if (item.id === 'again') {
      this.startListening();
    } else if (item.id === 'home') {
      // 一次 delta 回首页，不连退两次（防退出应用）
      wx.navigateBack({ delta: this._from === 'home' ? 1 : 2 });
    }
  },

  onTapMenuItem(event) {
    var idx = event.currentTarget ? event.currentTarget.dataset.index : undefined;
    if (typeof idx !== 'number') return;
    this.setData({ menuIdx: idx });
    this._executeMenuItem();
  },

  onTapStart() {
    var st = this.data.state;
    if (st === 'ready' || st === 'empty') {
      this.startListening();
    } else if (st === 'answered') {
      this.setData({ state: 'ready', question: '', interimText: '', skeleton: [], stance: '', closingHook: '', isFallback: false, boundaryMsg: '' });
    } else if (st === 'error') {
      this.startListening();
    }
  },

  startListening() {
    console.log('[PitchHUD][ASR] startListening called');
    this._abortRecognition();
    this._cleanupListenTimer();
    this._cleanupInboxPoller();
    this._cleanupRestartTimer();
    this._cleanupWxSpeech();
    clearAsrInbox();
    this._lastInboxId = null;
    this._waitingInjection = false;
    this._restartAttempts = 0;
    this._generating = false;
    this.setData({ state: 'listening', question: '', interimText: '', skeleton: [], stance: '', closingHook: '', isFallback: false, boundaryMsg: '', errMsg: '', notice: '', menuOpen: false });

    this._startInboxPoller();

    // 并行路径 1：wx.speech.startRecognition（回调式，模拟器可能通过此路径注入文本）
    this._startWxSpeech();

    // 路径 2：全局 SpeechRecognition（EventTarget 模式）
    var rec = null;
    var startFailed = false;
    try {
      rec = new SpeechRecognition();
    } catch (e) {
      startFailed = true;
      console.log('[PitchHUD][ASR] SpeechRecognition constructor failed:', e.message || e);
    }

    if (!startFailed && !rec) {
      startFailed = true;
      console.log('[PitchHUD][ASR] SpeechRecognition constructor returned falsy');
    }

    if (startFailed) {
      this.setData({ state: 'listening', interimText: '等待语音输入…', errMsg: '' });
      var selfConstruct = this;
      this._listenTimer = setTimeout(function () {
        if (selfConstruct.data.state === 'listening') {
          selfConstruct._cleanupListenTimer();
          selfConstruct.setData({ state: 'ready', interimText: '' });
        }
      }, LISTEN_TIMEOUT_MS);
      return;
    }

    rec.interimResults = true;
    rec.lang = 'zh-CN';
    rec.maxAlternatives = 1;

    var self = this;
    var finalReceived = false;

    rec.onresult = function (event) {
      var extracted = self._extractTranscript(event);
      if (extracted.isFinal && extracted.transcript) {
        finalReceived = true;
        console.log('[PitchHUD][ASR] onresult final:', extracted.transcript.substring(0, 30));
        self._consumeTranscript(extracted.transcript, 'onresult-final');
      } else if (extracted.transcript) {
        self.setData({ interimText: extracted.transcript });
      }
    };

    rec.onerror = function (event) {
      var errCode = (event && event.error) || 'unknown';
      var errMsg = (event && event.message) || errCode;
      console.log('[PitchHUD][ASR] onerror code:', errCode, 'message:', errMsg);

      // 所有错误都保持 listening 态（不进 error 态堵死链路）
      if (errCode === 'no-speech' || errCode === 'aborted') {
        self._cleanupListenTimer();
        if (!finalReceived) {
          var interim = self.data.interimText;
          if (interim && interim !== '等待语音输入…') {
            self._consumeTranscript(interim, 'onerror-nospeech-interim');
          } else if (self.data.state === 'listening') {
            self.setData({ state: 'ready', interimText: '' });
          }
        }
        return;
      }

      // 其他所有错误（包括 media stream / not-allowed / network / unknown）：
      // 保持 listening 态，设置 _waitingInjection=true
      // onend 会触发 _tryRestart 持续重启维持活跃实例
      self._waitingInjection = true;
      if (self.data.state === 'listening') {
        self.setData({ interimText: '等待语音输入…' });
      }
      // 重新计时 15s 听题超时（从 onerror 起重新开始等待）
      self._cleanupListenTimer();
      self._listenTimer = setTimeout(function () {
        if (self.data.state === 'listening') {
          self._cleanupListenTimer();
          self._cleanupInboxPoller();
          self._cleanupRestartTimer();
          self._cleanupWxSpeech();
          self._stopRecognition();
        }
      }, LISTEN_TIMEOUT_MS);
      console.log('[PitchHUD][ASR] onerror: kept listening, _waitingInjection=true, reset 15s timer');
    };

    rec.onend = function () {
      if (finalReceived || self.data.state !== 'listening') {
        self._recognition = null;
        return;
      }

      // _waitingInjection=true：onerror 导致的 onend
      // 不置空 _recognition，通过 _tryRestart 持续重启维持活跃实例
      if (self._waitingInjection) {
        console.log('[PitchHUD][ASR] onend: _waitingInjection=true, scheduling restart');
        self._tryRestart();
        return;
      }

      // 正常结束（stop()/超时）— 清 timer 并收尾
      self._recognition = null;
      self._cleanupListenTimer();
      var interim = self.data.interimText;
      if (interim && interim !== '等待语音输入…') {
        self._consumeTranscript(interim, 'onend-interim');
      } else {
        self.setData({ state: 'ready', interimText: '' });
      }
    };

    this._recognition = rec;

    // 15s 听题超时 → stop() 优雅收尾
    this._listenTimer = setTimeout(function () {
      if (self.data.state === 'listening') {
        self._cleanupListenTimer();
        self._cleanupRestartTimer();
        self._cleanupWxSpeech();
        self._stopRecognition();
      }
    }, LISTEN_TIMEOUT_MS);

    try {
      rec.start();
      console.log('[PitchHUD][ASR] rec.start() succeeded');
    } catch (e) {
      console.log('[PitchHUD][ASR] rec.start() threw:', e.message || e);
      this._recognition = rec;
      this.setData({ state: 'listening', interimText: '等待语音输入…' });
    }
  },

  async generateSkeleton(question) {
    // 占位/唤醒词/空文本绝不生成（v1.0.5 实测：占位问题触发生成后卡在生成中）
    if (!isUsableQuestion(question)) {
      console.log('[PitchHUD][ASR] generateSkeleton skipped unusable question');
      this._generating = false;
      this.setData({
        state: this.data.history.length > 0 ? 'ready' : 'empty',
        interimText: '',
        question: '',
        notice: '没听清，再按 Enter 听题',
      });
      return;
    }
    if (this._generating) {
      console.log('[PitchHUD][ASR] generateSkeleton skipped: already generating');
      return;
    }
    this._generating = true;
    var genId = (this._genSeq || 0) + 1;
    this._genSeq = genId;
    console.log('[PitchHUD][ASR] generateSkeleton start, question:', question.substring(0, 30));
    this.setData({ state: 'generating', question: question, notice: '', menuOpen: false });
    var self = this;
    var settled = false;
    function finishWithFallback(reason) {
      if (settled || self._genSeq !== genId) return;
      settled = true;
      self._generating = false;
      self._cleanupGenerateTimer();
      if (self._lmSession) {
        try { self._lmSession.destroy(); } catch (e) {}
        self._lmSession = null;
      }
      console.warn('[PitchHUD][ASR] generateSkeleton fallback:', reason);
      self._applyFallback(question, reason);
    }
    // 双保险超时：定时器 + Promise.race。旧版只有定时器，模拟器实测 >10s 未兜底；
    // raceTimeout 不依赖 LM promise 是否 resolve，超时必走预设骨架
    this._generateTimer = setTimeout(function () {
      finishWithFallback('生成超时，已使用预设骨架');
    }, GENERATE_TIMEOUT_MS);
    var lmWork = (async function () {
      var contextTitle = self.data.cardTitle || '当前提纲';
      var promptText = '提纲标题：' + contextTitle + '。问题：' + question;
      var LanguageModel = (await import('language-model')).LanguageModel;
      var status = await LanguageModel.availability();
      if (status !== 'available') {
        console.log('[PitchHUD][ASR] LanguageModel availability:', status);
        return null;
      }
      var session = await LanguageModel.create({
        initialPrompts: [
          { role: 'system', content: SYSTEM_PROMPT },
        ],
      });
      self._lmSession = session;
      var rawResult = await session.prompt(promptText);
      try { session.destroy(); } catch (e) {}
      if (self._lmSession === session) self._lmSession = null;
      return self._parseSkeletonJSON(rawResult);
    })();
    try {
      var parsed = await raceTimeout(lmWork, GENERATE_TIMEOUT_MS, '生成超时，已使用预设骨架');
      if (settled || this._genSeq !== genId) return;
      settled = true;
      this._cleanupGenerateTimer();
      this._generating = false;
      if (parsed && parsed.points && parsed.points.length > 0) {
        var pts = parsed.points.slice(0, 3);
        while (pts.length < 3) {
          pts.push('（补充要点）');
        }
        this._applySkeleton(question, {
          stance: parsed.stance || '',
          points: pts,
          closingHook: parsed.closing_hook || '',
        }, false);
      } else {
        this._applyFallback(question, '解析失败，已使用预设骨架');
      }
    } catch (e) {
      finishWithFallback((e && e.code === 'TIMEOUT') ? '生成超时，已使用预设骨架' : '生成失败，已使用预设骨架');
    }
  },

  _applySkeleton(question, skel, isFallback) {
    this._generating = false;
    var qa = {
      id: 'q_' + Date.now(),
      question: question,
      stance: skel.stance,
      skeleton: skel.points,
      closingHook: skel.closingHook,
      isFallback: isFallback,
      cardTitle: this.data.cardTitle,
      createdAt: Date.now(),
    };
    saveQA(qa);
    var history = getQA();
    this.setData({
      state: 'answered',
      question: question,
      stance: skel.stance,
      skeleton: skel.points,
      closingHook: skel.closingHook,
      isFallback: isFallback,
      history: history,
      historyIdx: 0,
      historyItem: history[0],
      interimText: '',
      notice: '',
      menuOpen: false,
    });
  },

  _applyFallback(question, reason) {
    this._generating = false;
    var fb = {
      stance: FALLBACK_SKELETON.stance,
      points: FALLBACK_SKELETON.points.slice(),
      closingHook: FALLBACK_SKELETON.closing_hook,
    };
    FALLBACK_SKELETON.question_captured = question;
    this._applySkeleton(question, fb, true);
    console.warn('[PitchHUD][ASR] fallback:', reason);
  },
};
</script>

<page>
  <view class="page-root">
    <view class="title-band">
      <text class="title-main">Q&A 救场</text>
      <text class="title-sub" ink:if="{{cardTitle}}">{{cardTitle}}</text>
    </view>

    <view class="content-band">
      <view class="center-state" ink:if="{{state === 'empty' && !menuOpen}}" bindtap="onTapStart">
        <text class="center-icon">◉</text>
        <text class="center-text">Enter 开始听题</text>
        <text class="center-hint">暂无历史问答</text>
        <text class="notice-text" ink:if="{{notice}}">{{notice}}</text>
      </view>

      <view class="center-state" ink:if="{{state === 'ready' && !menuOpen}}" bindtap="onTapStart">
        <text class="center-icon">◉</text>
        <text class="center-text">Enter 开始听题</text>
        <text class="center-hint" ink:if="{{history.length > 0}}">滑动翻历史 · {{historyIdx + 1}}/{{history.length}}</text>
        <text class="center-hint" ink:if="{{history.length === 0}}">暂无历史</text>
        <text class="boundary-msg" ink:if="{{boundaryMsg}}">{{boundaryMsg}}</text>
        <text class="notice-text" ink:if="{{notice}}">{{notice}}</text>
      </view>

      <view class="center-state" ink:if="{{state === 'listening' && !menuOpen}}">
        <text class="center-icon pulse">◉</text>
        <text class="center-text">正在收音…</text>
        <text class="interim-text" ink:if="{{interimText}}">{{interimText}}</text>
        <text class="center-hint" ink:if="{{!interimText}}">Enter 结束 · Backspace 取消</text>
        <text class="center-hint" ink:if="{{interimText}}">Enter 结束 · Backspace 取消</text>
      </view>

      <view class="center-state" ink:if="{{state === 'generating' && !menuOpen}}">
        <text class="center-text">生成骨架中…</text>
        <text class="generating-question" ink:if="{{question}}">{{question}}</text>
        <text class="center-hint">请稍候</text>
        <text class="notice-text" ink:if="{{notice}}">{{notice}}</text>
      </view>

      <scroll-view class="answer-scroll" scroll-y="true" ink:if="{{state === 'answered' && !menuOpen}}">
        <view class="answer-content">
          <view class="answer-block">
            <text class="answer-label">问</text>
            <text class="answer-text">{{question}}</text>
          </view>
          <text class="stance-text" ink:if="{{stance}}">{{stance}}</text>
          <view class="skeleton-block">
            <view class="skeleton-row" ink:for="{{skeleton}}" ink:key="*this">
              <text class="skeleton-num">{{index + 1}}</text>
              <text class="skeleton-text">{{item}}</text>
            </view>
          </view>
          <text class="closing-text" ink:if="{{closingHook}}">{{closingHook}}</text>
          <text class="fallback-tag" ink:if="{{isFallback}}">预设骨架</text>
          <text class="answer-hint">Enter 再问 · 滑动翻历史 · Backspace 菜单</text>
        </view>
      </scroll-view>

      <view class="center-state" ink:if="{{state === 'error' && !menuOpen}}" bindtap="onTapStart">
        <text class="center-icon">✕</text>
        <text class="center-text">{{errMsg}}</text>
        <text class="center-hint">Enter 重试 · Backspace 菜单</text>
      </view>

      <view class="menu-panel" ink:if="{{menuOpen}}">
        <text class="menu-title">Q&A 菜单</text>
        <view class="menu-list">
          <view
            class="menu-row"
            ink:for="{{menuItems}}"
            ink:key="id"
            data-index="{{index}}"
            bindtap="onTapMenuItem"
          >
            <view class="menu-marker">
              <view class="menu-marker-bar" ink:if="{{menuIdx === index}}"></view>
            </view>
            <text class="menu-label" ink:if="{{menuIdx === index}}">{{item.label}}</text>
            <text class="menu-label-dim" ink:if="{{menuIdx !== index}}">{{item.label}}</text>
          </view>
        </view>
        <text class="center-hint">滑动选择 · Enter 执行 · Backspace 关闭</text>
      </view>
    </view>

    <view class="hint-band">
      <text class="hint-text" ink:if="{{state === 'empty' && !menuOpen}}">{{hintEmpty}}</text>
      <text class="hint-text" ink:if="{{state === 'ready' && !menuOpen}}">{{hintReady}}</text>
      <text class="hint-text" ink:if="{{state === 'listening' && !menuOpen}}">{{hintListening}}</text>
      <text class="hint-text" ink:if="{{state === 'generating' && !menuOpen}}">{{hintGenerating}}</text>
      <text class="hint-text" ink:if="{{state === 'answered' && !menuOpen}}">{{hintAnswered}}</text>
      <text class="hint-text" ink:if="{{state === 'error' && !menuOpen}}">{{hintError}}</text>
      <text class="hint-text" ink:if="{{menuOpen}}">滑动选择 · Enter 执行 · Backspace 关闭</text>
    </view>
  </view>
</page>

<style>
.page-root {
  display: flex;
  flex-direction: column;
  width: 480px;
  height: 352px;
  background-color: #000000;
  padding: 12px 16px;
  box-sizing: border-box;
}

.title-band {
  height: 40px;
  display: flex;
  flex-direction: column;
  justify-content: center;
  flex-shrink: 0;
}

.title-main {
  font-size: 16px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.25;
}

.title-sub {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 2px;
}

.content-band {
  flex: 1 1 auto;
  min-height: 0;
  display: flex;
  flex-direction: column;
}

.center-state {
  flex: 1 1 auto;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
}

.center-icon {
  font-size: 22px;
  color: rgba(64,255,94,0.72);
  margin-bottom: 12px;
}

.center-icon.pulse {
  color: #40ff5e;
}

.center-text {
  font-size: 14px;
  color: rgba(64,255,94,0.72);
  line-height: 1.45;
  text-align: center;
}

.center-hint {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 8px;
  text-align: center;
}

.boundary-msg {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 8px;
  text-align: center;
}

.interim-text {
  font-size: 13px;
  color: #40ff5e;
  line-height: 1.45;
  text-align: center;
  margin-top: 8px;
  padding: 0 16px;
}

.generating-question {
  font-size: 13px;
  color: #40ff5e;
  line-height: 1.45;
  text-align: center;
  margin-top: 8px;
  padding: 0 16px;
}

.answer-scroll {
  flex: 1 1 auto;
  min-height: 0;
}

.answer-content {
  display: flex;
  flex-direction: column;
  padding: 0 4px;
}

.answer-block {
  display: flex;
  flex-direction: column;
  margin-bottom: 8px;
}

.answer-label {
  font-size: 10px;
  font-weight: 500;
  color: rgba(64,255,94,0.48);
  margin-bottom: 4px;
}

.answer-text {
  font-size: 14px;
  color: rgba(64,255,94,0.72);
  line-height: 1.45;
}

.stance-text {
  font-size: 14px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.4;
  margin-bottom: 12px;
}

.skeleton-block {
  display: flex;
  flex-direction: column;
}

.skeleton-row {
  display: flex;
  flex-direction: row;
  align-items: flex-start;
  margin-bottom: 8px;
}

.skeleton-num {
  font-size: 12px;
  font-weight: 500;
  color: #40ff5e;
  margin-right: 8px;
  line-height: 1.4;
  flex-shrink: 0;
}

.skeleton-text {
  font-size: 12px;
  color: rgba(64,255,94,0.72);
  line-height: 1.4;
}

.closing-text {
  font-size: 12px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 4px;
  margin-bottom: 8px;
}

.fallback-tag {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-bottom: 8px;
}

.answer-hint {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  margin-top: 12px;
  text-align: center;
}

.notice-text {
  font-size: 11px;
  color: #40ff5e;
  line-height: 1.35;
  margin-top: 8px;
  text-align: center;
}

.menu-panel {
  flex: 1 1 auto;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
}

.menu-title {
  font-size: 11px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-bottom: 8px;
  text-align: center;
}

.menu-list {
  display: flex;
  flex-direction: column;
}

.menu-row {
  display: flex;
  flex-direction: row;
  align-items: center;
  height: 40px;
  padding: 0 8px;
}

.menu-marker {
  width: 4px;
  height: 28px;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  margin-right: 12px;
}

.menu-marker-bar {
  width: 2px;
  height: 28px;
  background-color: #40ff5e;
}

.menu-label {
  font-size: 14px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.25;
}

.menu-label-dim {
  font-size: 14px;
  color: rgba(64,255,94,0.72);
  line-height: 1.25;
}

.hint-band {
  height: 40px;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.hint-text {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
}
</style>