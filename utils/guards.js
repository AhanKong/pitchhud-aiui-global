// PitchHUD 纯逻辑守卫 — 无 wx 依赖，可本地 node 测试
// raceTimeout：Promise 竞态超时（同步拉取 / LanguageModel 生成共用）
// isUsableQuestion：QA 提问有效性（占位文本/唤醒词绝不触发生成）
// promise 先完成用其结果；timeoutMs 内未完成以带 code='TIMEOUT' 的 Error 拒绝
// 不依赖 AbortController，模拟器/弱网下也能兜底
export function raceTimeout(promise, timeoutMs, timeoutMessage) {
  var timer = null;
  var timeout = new Promise(function (_, reject) {
    timer = setTimeout(function () {
      var err = new Error(timeoutMessage || '操作超时');
      err.code = 'TIMEOUT';
      reject(err);
    }, timeoutMs);
  });
  return Promise.race([promise, timeout]).then(
    function (value) { clearTimeout(timer); return value; },
    function (err) { clearTimeout(timer); throw err; }
  );
}

// 听题占位文本：rec.onerror / 构造失败时 interimText 被写成这些，
// 它们不是用户提问，结束听题时绝不能拿去 generateSkeleton（v1.0.5 实测 bug）
export var PLACEHOLDER_TEXTS = ['等待语音输入…', '等待语音输入', '正在收音…', '生成骨架中…'];

var WAKEUP_KEYWORDS = ['leqi', '乐奇', 'hirokid', 'heyrokid', 'rokid', 'clickaiassist'];

function _normalizeKeyword(text) {
  if (!text) return '';
  return String(text).toLowerCase().replace(/[\s\.,!?'"\-_]/g, '');
}

export function isUsableQuestion(text) {
  if (!text || typeof text !== 'string') return false;
  var trimmed = text.trim();
  if (!trimmed) return false;
  for (var i = 0; i < PLACEHOLDER_TEXTS.length; i++) {
    if (trimmed === PLACEHOLDER_TEXTS[i]) return false;
  }
  var normalized = _normalizeKeyword(trimmed);
  if (!normalized) return false;
  for (var j = 0; j < WAKEUP_KEYWORDS.length; j++) {
    if (normalized === WAKEUP_KEYWORDS[j]) return false;
  }
  return true;
}
