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
  return String(text).toLowerCase().replace(/[\s\.,!?'\"\-_]/g, '');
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

// truncateToBudget：按 UTF-16 单位预算截断，但绝不切开字素簇——
// emoji 代理对、ZWJ 序列（家庭/职业）、国旗区域指示符对、肤色修饰、
// 组合音标、变体选择符、键帽序列整体保留或整体丢弃，不产生孤立代理/半个簇。
// 输入里已有的孤立代理直接剔除。预算口径与旧 slice 一致，不放大显示宽度。
function _isClusterExtender(cp) {
  return (cp >= 0x0300 && cp <= 0x036f) || (cp >= 0x0483 && cp <= 0x0489)
    || (cp >= 0x0591 && cp <= 0x05bd) || cp === 0x05bf || (cp >= 0x05c1 && cp <= 0x05c2)
    || (cp >= 0x05c4 && cp <= 0x05c7) || (cp >= 0x064b && cp <= 0x065f) || cp === 0x0670
    || (cp >= 0x06d6 && cp <= 0x06dc) || (cp >= 0x0e31 && cp <= 0x0e3a)
    || (cp >= 0x0e47 && cp <= 0x0e4e) || (cp >= 0x1ab0 && cp <= 0x1aff)
    || (cp >= 0x1dc0 && cp <= 0x1dff) || (cp >= 0x20d0 && cp <= 0x20ff)
    || cp === 0x3099 || cp === 0x309a || (cp >= 0xfe00 && cp <= 0xfe0f)
    || (cp >= 0xfe20 && cp <= 0xfe2f) || (cp >= 0x1f3fb && cp <= 0x1f3ff)
    || (cp >= 0xe0020 && cp <= 0xe007f);
}
export function truncateToBudget(value, maxUnits) {
  var text = String(value == null ? '' : value);
  if (!maxUnits || maxUnits < 0) return '';
  var out = '';
  var i = 0;
  while (i < text.length) {
    var start = i;
    var cp = text.codePointAt(i);
    if (cp >= 0xd800 && cp <= 0xdfff) { i += 1; continue; } // 孤立代理剔除
    i += cp > 0xffff ? 2 : 1;
    if (cp >= 0x1f1e6 && cp <= 0x1f1ff && i < text.length) {
      var ri = text.codePointAt(i);
      if (ri >= 0x1f1e6 && ri <= 0x1f1ff) i += 2; // 国旗成对
    }
    while (i < text.length) {
      var c = text.codePointAt(i);
      if (c === 0x200d) { // ZWJ 连接下一个基字，整簇同进同出
        if (i + 1 >= text.length) { i += 1; break; }
        var nc = text.codePointAt(i + 1);
        if (nc >= 0xd800 && nc <= 0xdfff) { i += 2; break; }
        i += 1 + (nc > 0xffff ? 2 : 1);
        continue;
      }
      if (_isClusterExtender(c)) { i += c > 0xffff ? 2 : 1; continue; }
      break;
    }
    var cluster = text.slice(start, i);
    if (out.length + cluster.length > maxUnits) break;
    out += cluster;
  }
  return out;
}
