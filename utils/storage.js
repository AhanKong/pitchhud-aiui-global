import wx from 'wx';
import { sanitizeOutlineCards, pickActiveOutline, countOutlines } from '../config/sync.js';

const KEY_OUTLINE = 'pitchhud_outline';
const KEY_SYNC_CODE = 'pitchhud_sync_code';
const KEY_QA = 'pitchhud_qa';
const KEY_QA_CURRENT_CARD = 'pitchhud_qa_current_card';
const KEY_PROMPTER_CARD_IDX = 'pitchhud_prompter_card_idx';
const KEY_ASR_INBOX = 'pitchhud_asr_inbox';

// 提纲上限：最多 5 份，超限丢弃最旧（unshift 后从尾部截断）
const OUTLINE_MAX = 5;
// QA 历史上限：最多 50 条
const QA_MAX = 50;

// 存储结构说明：
// pitchhud_outline   → Array<{ id: string, title: string, points: string[] }>，最多 5 份
// pitchhud_sync_code → string，4 位同步码
// pitchhud_qa        → Array<{ id, question, skeleton, cardTitle, createdAt }>，最多 50 条
// pitchhud_qa_current_card → string，QA 页从 PROMPTER 带入的当前卡片标题
// pitchhud_prompter_card_idx → number，PROMPTER 翻卡索引
// pitchhud_asr_inbox    → { id: string, text: string, ts: number }，单条覆盖式写入，Worker→Page 转写文本中转

export function getOutline() {
  try {
    const raw = wx.getStorageSync(KEY_OUTLINE);
    return Array.isArray(raw) ? raw : [];
  } catch (e) {
    return [];
  }
}

export function saveOutline(cards) {
  if (!Array.isArray(cards)) return [];
  try {
    wx.setStorageSync(KEY_OUTLINE, cards);
  } catch (e) {
    // ignore write failure
  }
  return cards;
}

// 追加一份提纲（同步页 4 位码拉取成功后调用），上限 5 份，超限丢弃最旧
// 入库前清洗校验；旧扁平形状先归一成 Card[][]，避免形状混杂导致提词页读空
export function appendOutline(cards) {
  var clean = sanitizeOutlineCards(cards);
  if (clean.length === 0) return getOutline();
  var raw = getOutline();
  var list = [];
  for (var i = 0; i < raw.length; i++) {
    if (Array.isArray(raw[i])) {
      var outline = sanitizeOutlineCards(raw[i]);
      if (outline.length > 0) list.push(outline);
    }
  }
  if (list.length === 0) {
    var flat = sanitizeOutlineCards(raw);
    if (flat.length > 0) list.push(flat);
  }
  list.push(clean);
  while (list.length > OUTLINE_MAX) {
    list.shift();
  }
  try {
    wx.setStorageSync(KEY_OUTLINE, list);
  } catch (e) {
    // ignore write failure
  }
  return list;
}

// 获取当前激活的提纲（最新一份），无/坏数据返回空数组（提词页回退示例提纲）
// 兼容旧 bug 形状：v1.0.5 同步页 saveOutline(DEMO_OUTLINE) 直存扁平 Card[]，
// 旧 getActiveOutline 取 last 为卡对象、非数组便返回 []，是「二级页无内容」的来源之一
export function getActiveOutline() {
  return pickActiveOutline(getOutline());
}

export function getOutlineCount() {
  return countOutlines(getOutline());
}

export function getSyncCode() {
  try {
    const raw = wx.getStorageSync(KEY_SYNC_CODE);
    return typeof raw === 'string' ? raw : '';
  } catch (e) {
    return '';
  }
}

export function saveSyncCode(code) {
  try {
    wx.setStorageSync(KEY_SYNC_CODE, code);
  } catch (e) {
    // ignore write failure
  }
  return code;
}

export function getQA() {
  try {
    const raw = wx.getStorageSync(KEY_QA);
    return Array.isArray(raw) ? raw : [];
  } catch (e) {
    return [];
  }
}

export function saveQA(qa) {
  const list = getQA();
  list.unshift(qa);
  if (list.length > QA_MAX) list.length = QA_MAX;
  try {
    wx.setStorageSync(KEY_QA, list);
  } catch (e) {
    // ignore write failure
  }
  return list;
}

// 冻结包 QA 救场卡批量入历史：冻结卡置顶（QA 页 history[0] 先展示），
// 按 id 去重（同一冻结包重复输码不刷屏），旧历史保留在后，上限 QA_MAX。
export function saveFreezeQA(qaList) {
  if (!Array.isArray(qaList) || qaList.length === 0) return getQA();
  var seen = {};
  var merged = [];
  var i;
  for (i = 0; i < qaList.length; i++) {
    var item = qaList[i];
    if (!item || typeof item !== 'object' || !item.id || seen[item.id]) continue;
    seen[item.id] = true;
    merged.push(item);
  }
  var old = getQA();
  for (i = 0; i < old.length; i++) {
    if (old[i] && old[i].id && seen[old[i].id]) continue;
    merged.push(old[i]);
  }
  if (merged.length > QA_MAX) merged.length = QA_MAX;
  try {
    wx.setStorageSync(KEY_QA, merged);
  } catch (e) {
    // ignore write failure
  }
  return merged;
}

export function getCurrentCardTitle() {
  try {
    const raw = wx.getStorageSync(KEY_QA_CURRENT_CARD);
    return typeof raw === 'string' ? raw : '';
  } catch (e) {
    return '';
  }
}

export function saveCurrentCardTitle(title) {
  try {
    wx.setStorageSync(KEY_QA_CURRENT_CARD, title);
  } catch (e) {
    // ignore write failure
  }
  return title;
}

export function getPrompterCardIdx() {
  try {
    const raw = wx.getStorageSync(KEY_PROMPTER_CARD_IDX);
    return typeof raw === 'number' ? raw : 0;
  } catch (e) {
    return 0;
  }
}

export function savePrompterCardIdx(idx) {
  try {
    wx.setStorageSync(KEY_PROMPTER_CARD_IDX, idx);
  } catch (e) {
    // ignore write failure
  }
  return idx;
}

// === ASR 收件箱 ===
// Worker onTranscription 写入，QA 页轮询消费
// 结构：{ id: string, text: string, ts: number }，单条覆盖式

export function getAsrInbox() {
  try {
    const raw = wx.getStorageSync(KEY_ASR_INBOX);
    if (raw && typeof raw === 'object' && typeof raw.id === 'string') {
      return raw;
    }
    return null;
  } catch (e) {
    return null;
  }
}

export function setAsrInbox(text) {
  var msg = {
    id: 'asr_' + Date.now(),
    text: text,
    ts: Date.now(),
  };
  try {
    wx.setStorageSync(KEY_ASR_INBOX, msg);
  } catch (e) {
    // ignore write failure
  }
  return msg;
}

export function clearAsrInbox() {
  try {
    wx.setStorageSync(KEY_ASR_INBOX, null);
  } catch (e) {
    // ignore write failure
  }
}
