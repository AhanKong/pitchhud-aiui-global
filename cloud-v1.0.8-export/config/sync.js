// PitchHUD 同步配置 — 4 位码中转（复用闪记 relay，免费 pages.dev）
// 手机端：打开 SYNC_BASE_URL，题干填提纲标题、答案填要点，生成 4 位码
// 眼镜端：同步页输码 → GET {SYNC_BASE_URL}/api/shanji/deck/:code 拉取
// 返回格式（闪记 worker/index.js handleGetDeck）：
//   { deck_id, deck_name, author_tag, cards: [{ type, level, front, answer, trap }] }
// 错码/过期：HTTP 404 { error: 'DECK_NOT_FOUND', message: '该 4 位码不存在或已过期（有效期 7 天）' }

export const SYNC_BASE_URL = 'https://shanji-relay.pages.dev';

export const SYNC_CONFIG = {
  baseUrl: SYNC_BASE_URL,
  fetchTimeoutMs: 8000, // 单次拉取 8 秒超时竞态，弱网不卡死
};

// 演示用提纲卡片（未同步时兜底，页面明示「示例提纲」，不冒充同步成功）
export const DEMO_OUTLINE = [
  { id: 'c1', title: '项目概述', points: ['问题定义与市场痛点', '解决方案一句话', '核心指标与里程碑'] },
  { id: 'c2', title: '技术架构', points: ['系统分层设计', '关键技术选型', '性能与扩展性'] },
  { id: 'c3', title: '商业模式', points: ['盈利路径', '获客策略', '成本结构'] },
];

var MAX_CARDS = 50;
var MAX_POINTS = 5;

function _cleanText(value, maxLen) {
  if (value == null) return '';
  var text = String(value).trim();
  if (maxLen && text.length > maxLen) text = text.slice(0, maxLen);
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
    cards.push({
      id: _cleanText(raw.id, 40) || ('card_' + (cards.length + 1)),
      title: title,
      points: points,
    });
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
