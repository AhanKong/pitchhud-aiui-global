# PitchHUD

## 身份

PitchHUD：眼镜上的提词与救场 HUD，面向 pitch/汇报场景的演讲者。招牌叙事「练-冻-演」：台下练、冻成一包上眼镜、台上演；HOME/同步/提词/QA 以冻/演状态标识统一产品语言。

在演讲中逐张翻阅提纲卡片，紧急时两键直达 Q&A 救场。赛事方确认后可能以「课堂汇报版」名称提审，品牌名称已抽离到 `config/brand.js`。

## 能力边界

- **提纲翻卡（PROMPTER）**：提纲卡片序列，ArrowUp/Down 翻卡（350ms 防抖），Enter 切换显示/黑屏隐身，Backspace 呼出菜单
- **Q&A 救场（QA）**：SpeechRecognition 听题（Plan B 事件触发） → LanguageModel 生成结构化 JSON 骨架回答（4.5s 超时降级预设卡）→ 可翻历史/预设
  - **ASR 链路**：语音唤醒通过 `onVoiceWakeup(event)` 接收（App 级 `app.js` + Page 级 `qa.ink` 双层兜底）。`VoiceWakeupEvent.keyword` 携带唤醒词或文本。唤醒词（leqi/乐奇/hirokid/heyrokid/rokid/clickaiassist，大小写不敏感去空格标点比对）只进 listening 等待态绝不生成；非唤醒词文本写入 `pitchhud_asr_inbox` 收件箱 → QA 页 500ms 轮询消费 → `generateSkeleton`
  - **enableWorldAwareness**：QA 页 `onLoad` 调用 `this.enableWorldAwareness()` 正式开启 Page 级语音唤醒感知（events.md 要求）
  - **onerror/onend 保持 listening**：SpeechRecognition `start()` 失败后 `onerror` 触发，设置 `_waitingInjection=true` 标志，15s 硬上限自 startListening 起算、onerror 不重置，到时强制回待机；`onend` 检查此标志，为 true 时保持 listening 不回 ready，等待收件箱注入或超时
  - **收件箱机制**：App 级 `onVoiceWakeup` 和 Page 级 `onVoiceWakeup` 提取到非唤醒词文本后写入 `pitchhud_asr_inbox`（`{id, text, ts}` 单条覆盖式）；QA 页 `startListening` 时 `clearAsrInbox()` 清空旧文本并重置 `_lastInboxId`
  - **Worker 边界**：`AgentWorkerOptions` 运行时事实只有 `onOpen`，Worker 不提供 `onVoiceWakeup`/`onTranscription`/media capture。`workers/init.js` 的 `onTranscription` 已标注为未确认占位，运行时不会调用
- **同步提纲（SYNC，v1.0.8）**：手机打开 shanji-relay.pages.dev，题干填标题、答案填要点生成 4 位码；眼镜输码 GET `/api/shanji/deck/:code` 拉取（10s 超时竞态+重试一次），front→title、answer/trap→points 存入提纲后进提词。无演示码冒充，错码中文提示留在输码态；未同步时提词页明示「示例提纲」
- **品牌解耦**：应用名称与文案常量存放在 `config/brand.js`，同步端点与轮询参数存放在 `config/sync.js`

## 页面流转

- HOME → PROMPTER / SYNC / QA(from=home)：navigateTo
- PROMPTER 菜单（Backspace）：继续提词=关菜单回当前卡不跳页；进入 Q&A 救场=navigateTo QA(from=prompter)；回首页=navigateBack
- QA 菜单（Backspace 呼出）：继续提词（from=prompter navigateBack 回原卡 / from=home redirectTo 提词页）、再听一题、回首页（navigateBack delta 一次到位，不连退）
- QA 占位文本（等待语音输入…）/唤醒词绝不触发生成；LanguageModel 生成 4.5s 定时器+Promise.race 双保险超时走预设骨架

## Phase 2 接真闭环

- **QA 骨架生成**：LanguageModel 严格 JSON 输出 `{question_captured, stance, points, closing_hook}`（points 为数组），解析失败/超时 4.5s 降级预设卡（标注「预设骨架」）
- **SYNC 拉取（v1.0.8）**：`config/sync.js` 的 `SYNC_BASE_URL` 指向闪记 relay，输码 GET 拉取（10s 超时，超时/网络自动重试一次，错误中文映射），`normalizeDeckToOutline` 映射后 `appendOutline` 追加存储；存储读取兼容旧扁平 Card[] 形状并清洗坏数据
- **localStorage 提纲上限**：最多 5 份，超限丢弃最旧（LRU 裁剪）
- **自定义图标**：`assets/icon.svg`（64×64 单绿风格：提词卡+救场波形），HOME 页 title-band 引用

## 平台约束

- 目标设备：Rokid Glasses（单色绿透明显示 480×352，硬件键输入）
- 交互：严格 4 键体系——ArrowUp/Down 移动选中、Enter 确认/激活、Backspace 返回/呼出菜单；废弃长按和双击手势，禁止 GlobalHook 模拟长按
- 防抖：方向键 1200ms alias 去重（PROMPTER 翻卡 350ms 专用防抖替代）；GlobalHook↔Enter 650ms 跨键防抖；所有页 phantom guard 800ms
- 视觉：单色绿设计系统（monochrome-green），不使用其他色相
- 权限：app.json 仅 RECORD_AUDIO（QA 救场听题）；无 CAMERA。同步 fetch 的网络权限云端枚举未确认，未猜写 app.json——导入模拟器后须实测拉取，若被平台拦截，在 AIUI 真机调试/提审页勾选网络权限并填用途「4位码同步提纲」，麦克风用途填「QA救场听题」

## 数据与隐私

- 提纲卡片：存储在 `pitchhud_outline`（最多 5 份 Card[][]），从 SYNC 轮询拉取或演示兜底
- 问答历史：存储在 `pitchhud_qa`（最多 50 条），不上传外部服务
- 同步码：存储在 `pitchhud_sync_code`，演示生成或后端拉取
- 翻卡索引：存储在 `pitchhud_prompter_card_idx`
- 当前卡片标题：存储在 `pitchhud_qa_current_card`，PROMPTER→QA 交接
- LanguageModel 调用的文本由平台运行时处理
