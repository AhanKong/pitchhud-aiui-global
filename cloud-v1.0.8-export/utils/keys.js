// PitchHUD 按键工具 — 严格 4 键体系
// ArrowUp/ArrowDown 移动选中、Enter 确认/激活、Backspace 返回/菜单
// 废弃长按和双击手势，禁止 GlobalHook 模拟长按

export const PHANTOM_WINDOW_MS = 800;
export const ALIAS_DEDUPE_MS = 1200;
export const ACTION_DEDUPE_MS = 600;
export const CARD_DEBOUNCE_MS = 350;
export const CROSS_KEY_DEDUP_MS = 650;

const DIR_PREV = -1;
const DIR_NEXT = 1;

export function directionDelta(code) {
  if (code === 'ArrowUp' || code === 'ArrowLeft') return DIR_PREV;
  if (code === 'ArrowDown' || code === 'ArrowRight') return DIR_NEXT;
  return 0;
}

export function isDirectionKey(code) {
  return directionDelta(code) !== 0;
}

export function detectAction(code) {
  if (code === 'Enter' || code === 'Space') return 'confirm';
  if (code === 'Backspace' || code === 'Escape') return 'back';
  if (code === 'ArrowUp' || code === 'ArrowLeft') return 'prev';
  if (code === 'ArrowDown' || code === 'ArrowRight') return 'next';
  if (code === 'GlobalHook') return 'hook';
  return 'none';
}

export function moveSelection(items, currentIdx, code) {
  const list = Array.isArray(items) ? items : [];
  if (!list.length || !isDirectionKey(code)) return currentIdx;
  const delta = directionDelta(code);
  const next = currentIdx + delta;
  return Math.min(list.length - 1, Math.max(0, next));
}

export function isPhantomKey(page) {
  if (!page || !page._armedAt) return false;
  return Date.now() - page._armedAt < PHANTOM_WINDOW_MS;
}

// 方向键 alias 去重（1200ms）— PROMPTER 翻卡除外（使用 shouldDedupCard）
export function shouldDedupDirection(page, code) {
  const delta = directionDelta(code);
  if (delta === 0) return false;
  const now = Date.now();
  if (page._lastDirDelta === delta && page._lastDirUntil && now < page._lastDirUntil) {
    return true;
  }
  page._lastDirDelta = delta;
  page._lastDirUntil = now + ALIAS_DEDUPE_MS;
  return false;
}

export function shouldDedupAction(page) {
  const now = Date.now();
  if (page._lastActionAt && now - page._lastActionAt < ACTION_DEDUPE_MS) {
    return true;
  }
  page._lastActionAt = now;
  return false;
}

// PROMPTER 翻卡专用防抖（350ms，替代 1200ms alias）
export function shouldDedupCard(page) {
  const now = Date.now();
  if (page._lastCardAt && now - page._lastCardAt < CARD_DEBOUNCE_MS) {
    return true;
  }
  page._lastCardAt = now;
  return false;
}

// GlobalHook ↔ Enter 跨键防抖去重（650ms）
// 防止真机单次按压同时触发 GlobalHook 和 Enter 导致双触发
export function shouldDedupCrossKey(page, code) {
  if (code !== 'Enter' && code !== 'GlobalHook') return false;
  const now = Date.now();
  if (page._lastCrossKeyAt && now - page._lastCrossKeyAt < CROSS_KEY_DEDUP_MS) {
    return true;
  }
  page._lastCrossKeyAt = now;
  return false;
}

export function armPhantomGuard(page) {
  page._armedAt = Date.now();
}
