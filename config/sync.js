// PitchHUD 同步配置 — 4 位码中转（复用闪记 relay，免费 pages.dev）
// 手机端：打开 SYNC_BASE_URL，题干填提纲标题、答案填要点，生成 4 位码
// 眼镜端：同步页输码 → GET {SYNC_BASE_URL}/api/shanji/deck/:code 拉取
// 返回格式（闪记 worker/index.js handleGetDeck）：
//   { deck_id, deck_name, author_tag, cards: [{ type, level, front, answer, trap }] }
// 错码/过期：HTTP 404 { error: 'DECK_NOT_FOUND', message: '该 4 位码不存在或已过期（有效期 7 天）' }

import { truncateToBudget } from '../utils/guards.js';

export const SYNC_BASE_URL = 'https://shanji-relay.pages.dev';

export const SYNC_CONFIG = {
  baseUrl: SYNC_BASE_URL,
  fetchTimeoutMs: 10000, // 单次拉取 10 秒超时竞态（模拟器弱网放宽），失败自动重试一次
};

// 演示用提纲卡片（未同步时兜底，页面明示「示例提纲」，不冒充同步成功）
export const DEMO_OUTLINE = [
  { id: 'c1', title: '项目概述', points: ['问题定义与市场痛点', '解决方案一句话', '核心指标与里程碑'], rescue_line: '先讲结论：痛点真实、方案已落地', bridge: '接下来看技术怎么实现' },
  { id: 'c2', title: '技术架构', points: ['系统分层设计', '关键技术选型', '性能与扩展性'], rescue_line: '记住分层与选型理由即可', bridge: '技术成立，再看怎么赚钱' },
  { id: 'c3', title: '商业模式', points: ['盈利路径', '获客策略', '成本结构'], rescue_line: '回到盈利路径与成本两点', bridge: '最后总结核心指标' },
];

// 同步拉取错误映射：模拟器/平台底层英文报错（如 Request timeout）绝不直达用户
// 返回 { message: 中文提示, retryable: 是否值得自动重试一次 }
export function mapSyncError(err, status) {
  if (status === 404) return { message: '码无效或已过期，手机重新生成', retryable: false };
  if (status === 410) return { message: '该码已失效，手机重新生成', retryable: false };
  if (status) return { message: '拉取失败（' + status + '），稍后重试', retryable: status >= 500 };
  var raw = String((err && (err.message || err.errMsg)) || err || '').toLowerCase();
  if (raw.indexOf('timeout') >= 0 || raw.indexOf('timed out') >= 0 || (err && err.code === 'TIMEOUT')) {
    return { message: '网络超时，检查连接后重试', retryable: true };
  }
  if (raw.indexOf('冻结包校验') >= 0 || raw.indexOf('提纲格式') >= 0) {
    return { message: String(err.message || err), retryable: false };
  }
  return { message: '网络不可用，检查连接后重试', retryable: true };
}

var MAX_CARDS = 50;
var MAX_POINTS = 5;

function _cleanText(value, maxLen) {
  if (value == null) return '';
  var text = String(value).trim();
  // 字素簇安全截断：emoji/ZWJ/组合字符整簇同进同出，不产生孤立代理
  if (maxLen) text = truncateToBudget(text, maxLen);
  return text;
}

// 把任意来源的卡片数组清洗成云端提纲模型 [{ id, title, points[] }]
// 坏卡（无标题）丢弃；points 非数组/含非字符串时过滤；无要点时给占位要点，绝不产出空卡
export function sanitizeOutlineCards(rawCards) {
  if (!Array.isArray(rawCards)) return [];
  var cards = [];
  for (var i = 0; i < rawCards.length && cards.length < MAX_CARDS; i++) {
    var raw = rawCards[i];
    if (!raw || typeof raw !== 'object') continue;
    var title = _cleanText(raw.title || raw.front || raw.anchor, 40);
    if (!title) continue;
    var points = [];
    if (Array.isArray(raw.points)) {
      for (var j = 0; j < raw.points.length && points.length < MAX_POINTS; j++) {
        var p = _cleanText(raw.points[j], 60);
        if (p) points.push(p);
      }
    }
    if (points.length === 0) {
      var answer = _cleanText(raw.answer, 60);
      if (answer) points.push(answer);
      var trap = _cleanText(raw.trap, 60);
      if (trap) points.push('注意：' + trap);
    }
    if (points.length === 0) points.push('（本卡暂无要点）');
    var card = {
      id: _cleanText(raw.id, 40) || ('card_' + (cards.length + 1)),
      title: title,
      points: points,
    };
    // 冻结包救场锚点透传（普通 deck 无此字段，不影响旧形状；提词页暂不渲染，先保住数据）
    var rescue = _cleanText(raw.rescue_line, 60);
    if (rescue) card.rescue_line = rescue;
    var bridge = _cleanText(raw.bridge, 30);
    if (bridge) card.bridge = bridge;
    cards.push(card);
  }
  return cards;
}

// relay deck → 云端提纲模型。front→title，answer/trap→points（适配云端字段，不套本地 anchor/lines）
// 格式不对或无有效卡时返回 null，调用方给中文提示，绝不写入坏数据
export function normalizeDeckToOutline(deck) {
  if (!deck || typeof deck !== 'object' || !Array.isArray(deck.cards)) return null;
  var cards = sanitizeOutlineCards(deck.cards);
  if (cards.length === 0) return null;
  return {
    deckId: _cleanText(deck.deck_id, 60),
    deckName: _cleanText(deck.deck_name || deck.title, 40) || '同步提纲',
    cards: cards,
  };
}

// ===== FreezeBundle 冻结包消费（2026-12-24 接入审计 §3 第 3 步）=====
// 手机端陪练结束 POST /api/pitchhud/freeze 生成 4 位码，眼镜仍 GET /api/shanji/deck/:code，
// 响应即冻结包 JSON。此前 sync 页不识别 kind，qa_cards/rescue/checksum 被整段丢弃。
// 校验口径与 relay validateFreezeBundleInput / 本地 freeze-bundle.mjs 三方一致：
// kind + version + stage_policy 零 RTC 零外放 + FNV-1a checksum，任一不过整包拒绝，
// 绝不半包写入（台上禁止半包替换旧提纲）。

export function fnv1aHex(text) {
  var h = 0x811c9dc5;
  var str = String(text == null ? '' : text);
  for (var i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  var hex = h.toString(16);
  while (hex.length < 8) hex = '0' + hex;
  return hex;
}

export function isFreezeBundle(deck) {
  return !!deck && typeof deck === 'object' && deck.kind === 'pitchhud-freeze-bundle';
}

// 冻结包 → { deckName, cards, qa }；校验失败返回 null，调用方给中文提示、不写任何存储。
// qa 映射成云端 pitchhud_qa 历史形状（qa.ink _applySkeleton 同构）：
// { id, question, stance, skeleton[], closingHook, isFallback, cardTitle, createdAt }
export function normalizeFreezeBundle(bundle) {
  if (!isFreezeBundle(bundle)) return null;
  if (bundle.version !== 1) return null;
  if (!bundle.stage_policy || bundle.stage_policy.rtc !== 'off'
      || bundle.stage_policy.audio_output !== 'off') return null;
  var copy = {};
  for (var k in bundle) {
    if (Object.prototype.hasOwnProperty.call(bundle, k) && k !== 'checksum') copy[k] = bundle[k];
  }
  if (bundle.checksum !== fnv1aHex(JSON.stringify(copy))) return null;
  var cards = sanitizeOutlineCards(bundle.cards);
  if (cards.length === 0) return null;
  var deckName = _cleanText(bundle.deck_title, 40) || '冻结提纲';
  var createdAt = Date.parse(bundle.created_at);
  if (!isFinite(createdAt)) createdAt = 0;
  var qa = [];
  if (Array.isArray(bundle.qa_cards)) {
    for (var i = 0; i < bundle.qa_cards.length && qa.length < 30; i++) {
      var raw = bundle.qa_cards[i];
      if (!raw || typeof raw !== 'object' || !Array.isArray(raw.points)) continue;
      var skeleton = [];
      for (var j = 0; j < raw.points.length && skeleton.length < 3; j++) {
        var p = _cleanText(raw.points[j], 50);
        if (p) skeleton.push(p);
      }
      if (skeleton.length === 0) continue;
      qa.push({
        id: 'freeze_' + bundle.checksum + '_' + i,
        question: _cleanText(raw.question_captured, 60),
        stance: _cleanText(raw.stance, 60) || '直接回应提问，给出明确立场',
        skeleton: skeleton,
        closingHook: _cleanText(raw.closing_hook, 60),
        isFallback: false,
        cardTitle: deckName,
        createdAt: createdAt,
      });
    }
  }
  return { deckName: deckName, cards: cards, qa: qa };
}

// 从 pitchhud_outline 的存储值里挑当前激活提纲，兼容两种历史形状：
//   新形状 Card[][]（多份提纲，取最后一份）；旧 bug 形状 Card[]（saveOutline(DEMO_OUTLINE) 直存）
// 两种都清洗校验，坏数据返回 []，由提词页回退示例提纲
export function pickActiveOutline(raw) {
  if (!Array.isArray(raw) || raw.length === 0) return [];
  var last = raw[raw.length - 1];
  if (Array.isArray(last)) return sanitizeOutlineCards(last);
  // 扁平 Card[]：整表就是一份提纲
  return sanitizeOutlineCards(raw);
}

// 存储里有几份提纲（首页展示用），兼容扁平旧形状
export function countOutlines(raw) {
  if (!Array.isArray(raw) || raw.length === 0) return 0;
  var count = 0;
  for (var i = 0; i < raw.length; i++) {
    if (Array.isArray(raw[i]) && sanitizeOutlineCards(raw[i]).length > 0) count++;
  }
  if (count > 0) return count;
  return sanitizeOutlineCards(raw).length > 0 ? 1 : 0;
}
