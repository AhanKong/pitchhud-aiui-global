// PitchHUD 品牌配置 — 赛道命名解耦
// 赛事方确认后可在此修改 appName，不影响页面逻辑

export const appName = 'PitchHUD';

export const appTagline = '练在台下 · 冻成一包 · 演在台上';

export const pageTitles = {
  home: 'PitchHUD',
  sync: '冻 · 同步提纲',
  prompter: '演 · 提纲',
  qa: '演 · Q&A 救场',
};

export const hintTexts = {
  home: '滑动切换 · Enter 进入 · Backspace 退出',
  sync: '↑↓调数字 · Enter下一位 · 双击退位',
  prompterReady: '滑动翻卡 · Enter 黑屏 · Backspace 菜单',
  prompterHidden: 'Enter 恢复 · Backspace 菜单',
  prompterMenu: '滑动选择 · Enter 执行 · Backspace 返回',
  qaReady: 'Enter 听题 · 滑动翻历史 · Backspace 菜单',
  qaEmpty: 'Enter 听题 · Backspace 菜单',
  qaListening: 'Enter 结束 · Backspace 取消',
  qaGenerating: '生成中…',
  qaAnswered: 'Enter 再问 · 滑动翻历史 · Backspace 菜单',
  qaError: 'Enter 重试 · Backspace 菜单',
};

// 提词页菜单：继续提词只关菜单回当前卡（不跳页，绝不进空白二级页）
export const menuItems = [
  { id: 'resume', label: '演 · 继续提词', action: 'resume' },
  { id: 'qa', label: '演 · 进入 Q&A 救场', url: '/pages/qa/qa?from=prompter' },
  { id: 'home', label: '回首页', action: 'home' },
];

// QA 页菜单（Backspace 呼出）：继续提词按来源路由，见 qa.ink _executeMenuItem
export const qaMenuItems = [
  { id: 'resume', label: '演 · 继续提词' },
  { id: 'again', label: '再听一题' },
  { id: 'home', label: '回首页' },
];

export const boundaryTexts = {
  firstCard: '已经是第一张',
  lastCard: '已经是最后一张',
  noHistory: '暂无历史',
};

export const demoLabels = {
  outline: '练-冻-演 · 示例提纲',
  syncCode: '演示',
};
