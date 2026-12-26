import { setAsrInbox } from './utils/storage.js';

// 调试日志门控：默认关，本地排查 ASR 时改 true（与 qa.ink 同口径）
var DEBUG_ASR = false;
function _dbg() { if (DEBUG_ASR) console.log.apply(console, arguments); }

// 唤醒词列表 — App 级 onVoiceWakeup 收到这些 keyword 时只表示唤醒信号，不是有效提问
// 大小写不敏感、去空格标点后比对
var WAKEUP_KEYWORDS = ['leqi', '乐奇', 'hirokid', 'heyrokid', 'rokid', 'clickaiassist'];

function _normalizeKeyword(text) {
  if (!text) return '';
  return text.toLowerCase().replace(/[\s\.,!?'"\-_]/g, '');
}

export default {
  globalData: {
    lmAvailable: false,
  },

  onLaunch() {
    this.globalData.lmAvailable = false;
  },

  // App 级语音唤醒回调 — AppOptions 运行时事实确认成员
  // events.md: onVoiceWakeup(event) 同时是 App 级和 Page 级回调
  // VoiceWakeupEvent: extends Event { readonly keyword: string }
  // 模拟器语音面板可能通过 App 级而非 Page 级派发文本，此处兜底接收
  onVoiceWakeup(event) {
    var raw = '';
    if (event) {
      raw = event.keyword || '';
    }

    _dbg('[PitchHUD][ASR][app] onVoiceWakeup keyword rawLen:', (raw || '').length);

    if (!raw || !raw.trim()) {
      _dbg('[PitchHUD][ASR][app] onVoiceWakeup: empty keyword, signal only');
      return;
    }

    var text = raw.trim();

    // 检查是否为唤醒词本身
    var normalized = _normalizeKeyword(text);
    var isWakeupOnly = false;
    for (var i = 0; i < WAKEUP_KEYWORDS.length; i++) {
      if (normalized === WAKEUP_KEYWORDS[i]) {
        isWakeupOnly = true;
        break;
      }
    }

    if (isWakeupOnly) {
      // 唤醒词本身 — 不写入收件箱，只表示唤醒信号
      _dbg('[PitchHUD][ASR][app] onVoiceWakeup: wakeup keyword only, not writing inbox');
      return;
    }

    // 非唤醒词文本 — 写入收件箱供 QA 页轮询消费
    _dbg('[PitchHUD][ASR][app] onVoiceWakeup: valid transcript, len:', text.length, 'writing inbox');
    try {
      setAsrInbox(text);
    } catch (e) {
      _dbg('[PitchHUD][ASR][app] onVoiceWakeup: inbox write failed:', e.message || e);
    }
  },
};
