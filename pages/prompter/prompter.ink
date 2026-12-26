<script def>
{
  "navigationBarTitleText": "提纲"
}
</script>

<script setup>
import wx from 'wx';
import { pageTitles, hintTexts, menuItems, boundaryTexts, demoLabels } from '../../config/brand.js';
import { getActiveOutline, saveOutline, getPrompterCardIdx, savePrompterCardIdx, saveCurrentCardTitle } from '../../utils/storage.js';
import { DEMO_OUTLINE } from '../../config/sync.js';
import { isPhantomKey, armPhantomGuard, shouldDedupCard, shouldDedupDirection, shouldDedupAction, moveSelection } from '../../utils/keys.js';

export default {
  data: {
    state: 'ready',
    cards: [],
    cardIdx: 0,
    cardTitle: '',
    cardPoints: [],
    rescueLine: '',
    bridgeLine: '',
    cardTotal: 0,
    progressPct: 0,
    progressLabel: '',
    lockLabel: '锁航 · 离线冻结',
    menuIdx: 0,
    menuItems: menuItems,
    boundaryMsg: '',
    isDemo: false,
    demoLabel: demoLabels.outline,
    hintReady: hintTexts.prompterReady,
    hintHidden: hintTexts.prompterHidden,
    hintMenu: hintTexts.prompterMenu,
  },

  onLoad() {
    armPhantomGuard(this);
    this._loadCards();
  },

  onShow() {
    armPhantomGuard(this);
    this._loadCards();
  },

  onHide() {
    savePrompterCardIdx(this.data.cardIdx);
  },

  onUnload() {
    savePrompterCardIdx(this.data.cardIdx);
  },

  _loadCards() {
    // getActiveOutline 已清洗校验并兼容旧扁平形状；空/坏数据回退示例提纲，绝不渲染空卡
    var cards = getActiveOutline();
    var isDemo = false;
    if (!cards || cards.length === 0) {
      cards = DEMO_OUTLINE;
      isDemo = true;
      saveOutline([DEMO_OUTLINE]);
    }
    var idx = getPrompterCardIdx();
    if (typeof idx !== 'number' || idx < 0) idx = 0;
    if (idx >= cards.length) idx = cards.length - 1;
    var card = cards[idx] || cards[0];
    this.setData({
      cards: cards,
      cardIdx: idx,
      cardTitle: card.title || '提纲',
      cardPoints: (card.points && card.points.length > 0) ? card.points : ['（本卡暂无要点）'],
      // 冻结包救场锚点：忘词时一眼看到核心句 + 下一句衔接（普通提纲无此字段则不渲染）
      rescueLine: card.rescue_line || '忘词先停顿，回到本卡第一要点',
      bridgeLine: card.bridge || '',
      cardTotal: cards.length,
      progressPct: cards.length ? Math.round(((idx + 1) / cards.length) * 100) : 0,
      progressLabel: '航程 ' + (idx + 1) + '/' + cards.length + ' · 余 ' + (cards.length - idx - 1) + ' 卡',
      state: 'ready',
      isDemo: isDemo,
      boundaryMsg: '',
    });
  },

  _moveCard(delta) {
    var idx = this.data.cardIdx + delta;
    if (idx < 0) {
      this.setData({ boundaryMsg: boundaryTexts.firstCard });
      return;
    }
    if (idx >= this.data.cardTotal) {
      this.setData({ boundaryMsg: boundaryTexts.lastCard });
      return;
    }
    var card = this.data.cards[idx];
    if (!card) return;
    savePrompterCardIdx(idx);
    this.setData({
      cardIdx: idx,
      cardTitle: card.title || '提纲',
      cardPoints: (card.points && card.points.length > 0) ? card.points : ['（本卡暂无要点）'],
      rescueLine: card.rescue_line || '忘词先停顿，回到本卡第一要点',
      bridgeLine: card.bridge || '',
      progressPct: this.data.cardTotal ? Math.round(((idx + 1) / this.data.cardTotal) * 100) : 0,
      progressLabel: '航程 ' + (idx + 1) + '/' + this.data.cardTotal + ' · 余 ' + (this.data.cardTotal - idx - 1) + ' 卡',
      boundaryMsg: '',
    });
  },

  _openMenu() {
    this.setData({ state: 'menu', menuIdx: 0 });
  },

  _closeMenu() {
    this.setData({ state: 'ready' });
  },

  _executeMenuItem() {
    var item = this.data.menuItems[this.data.menuIdx];
    if (!item) return;
    if (item.url) {
      saveCurrentCardTitle(this.data.cardTitle);
      savePrompterCardIdx(this.data.cardIdx);
      wx.navigateTo({ url: item.url });
    } else if (item.action === 'resume') {
      // 继续提词：只关菜单，当前卡内容原样保留，不跳任何二级页
      this._closeMenu();
    } else if (item.action === 'home') {
      wx.navigateBack();
    }
  },

  onKeyDown(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    var st = this.data.state;

    if (code === 'ArrowUp' || code === 'ArrowLeft' || code === 'ArrowDown' || code === 'ArrowRight') {
      if (st === 'ready') {
        if (shouldDedupCard(this)) return;
        var delta = (code === 'ArrowUp' || code === 'ArrowLeft') ? -1 : 1;
        this._moveCard(delta);
      } else if (st === 'menu') {
        if (shouldDedupDirection(this, code)) return;
        var idx = moveSelection(this.data.menuItems, this.data.menuIdx, code);
        if (idx !== this.data.menuIdx) {
          this.setData({ menuIdx: idx });
        }
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
    }
  },

  onKeyUp(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    var st = this.data.state;

    if (code === 'Enter' || code === 'Space') {
      if (shouldDedupAction(this)) return;
      if (st === 'ready') {
        this.setData({ state: 'hidden' });
      } else if (st === 'hidden') {
        this.setData({ state: 'ready' });
      } else if (st === 'menu') {
        this._executeMenuItem();
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }

    if (code === 'Backspace') {
      if (st === 'ready' || st === 'hidden') {
        this._openMenu();
      } else if (st === 'menu') {
        this._closeMenu();
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }
  },

  onTapCard() {
    var st = this.data.state;
    if (st === 'ready') {
      this.setData({ state: 'hidden' });
    } else if (st === 'hidden') {
      this.setData({ state: 'ready' });
    }
  },
};
</script>

<page>
  <view class="page-root">
    <view class="title-band">
      <text class="title-main" ink:if="{{state !== 'hidden'}}">{{cardTitle}}</text>
      <text class="lock-chip" ink:if="{{state !== 'hidden'}}">{{lockLabel}}</text>
      <text class="title-nm" ink:if="{{state !== 'hidden'}}">{{cardIdx + 1}}/{{cardTotal}}</text>
    </view>

    <view class="content-band">
      <view class="card-ready" ink:if="{{state === 'ready'}}" bindtap="onTapCard">
        <view class="point-row" ink:for="{{cardPoints}}" ink:key="*this">
          <text class="point-mark">›</text>
          <text class="point-text">{{item}}</text>
        </view>
        <view class="anchor-band">
          <text class="anchor-line">─ ─ ─</text>
          <text class="anchor-dot">◎ 眼神锚点 · 看人，不读稿</text>
          <text class="anchor-line">─ ─ ─</text>
        </view>
        <view class="progress-track"><view class="progress-fill" style="width: {{progressPct}}%;"></view></view>
        <text class="progress-label">{{progressLabel}}</text>
        <view class="rescue-band" ink:if="{{rescueLine}}">
          <text class="rescue-mark">演·救场</text>
          <text class="rescue-text">{{rescueLine}}</text>
        </view>
        <text class="bridge-text" ink:if="{{bridgeLine}}">→ {{bridgeLine}}</text>
        <text class="boundary-msg" ink:if="{{boundaryMsg}}">{{boundaryMsg}}</text>
        <text class="demo-tag" ink:if="{{isDemo}}">{{demoLabel}} · 同步提纲后替换</text>
      </view>

      <view class="card-hidden" ink:if="{{state === 'hidden'}}">
        <view class="hidden-indicator"></view>
        <text class="hidden-text">已黑屏 · Enter 恢复</text>
      </view>

      <view class="menu-panel" ink:if="{{state === 'menu'}}">
        <text class="menu-title">演 · 提词菜单 · 当前「{{cardTitle}}」{{cardIdx + 1}}/{{cardTotal}}</text>
        <view class="menu-list">
          <view
            class="menu-row"
            ink:for="{{menuItems}}"
            ink:key="id"
          >
            <view class="menu-marker">
              <view class="menu-marker-bar" ink:if="{{menuIdx === index}}"></view>
            </view>
            <text class="menu-label" ink:if="{{menuIdx === index}}">{{item.label}}</text>
            <text class="menu-label-dim" ink:if="{{menuIdx !== index}}">{{item.label}}</text>
          </view>
        </view>
      </view>
    </view>

    <view class="hint-band">
      <text class="hint-text" ink:if="{{state === 'ready'}}">{{hintReady}}</text>
      <text class="hint-text-hidden" ink:if="{{state === 'hidden'}}">{{hintHidden}}</text>
      <text class="hint-text" ink:if="{{state === 'menu'}}">{{hintMenu}}</text>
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
  flex-direction: row;
  align-items: center;
  justify-content: space-between;
  flex-shrink: 0;
}

.title-main {
  font-size: 16px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.25;
}

.title-nm {
  font-size: 11px;
  font-family: monospace;
  color: rgba(64,255,94,0.48);
  line-height: 1.3;
}

.content-band {
  flex: 1 1 auto;
  min-height: 0;
  display: flex;
  flex-direction: column;
}

.card-ready {
  flex: 1 1 auto;
  display: flex;
  flex-direction: column;
  justify-content: center;
  padding: 0 4px;
}

.point-row {
  display: flex;
  flex-direction: row;
  align-items: flex-start;
  margin-bottom: 8px;
}

.point-mark {
  font-size: 14px;
  color: #40ff5e;
  margin-right: 8px;
  line-height: 1.45;
  flex-shrink: 0;
}

.point-text {
  font-size: 14px;
  color: rgba(64,255,94,0.72);
  line-height: 1.45;
}

.rescue-band {
  display: flex;
  flex-direction: row;
  align-items: flex-start;
  margin-top: 14px;
  padding-top: 10px;
  border-top: 1px solid rgba(64,255,94,0.24);
}

.rescue-mark {
  font-size: 10px;
  color: #000000;
  background-color: #40ff5e;
  padding: 1px 4px;
  margin-right: 8px;
  line-height: 1.4;
  flex-shrink: 0;
}

.rescue-text {
  font-size: 14px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.45;
}

.bridge-text {
  font-size: 11px;
  color: rgba(64,255,94,0.48);
  line-height: 1.4;
  margin-top: 6px;
}

.boundary-msg {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 12px;
  text-align: center;
}

.demo-tag {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 8px;
}

.card-hidden {
  flex: 1 1 auto;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  background-color: #000000;
}

.hidden-text {
  font-size: 18px;
  font-weight: 500;
  color: rgba(64,255,94,0.72);
  line-height: 1.4;
  text-align: center;
  margin-top: 16px;
}

.hint-text-hidden {
  font-size: 15px;
  font-weight: 500;
  color: rgba(64,255,94,0.72);
  line-height: 1.4;
  text-align: center;
}

.hidden-indicator {
  width: 100%;
  height: 1px;
  background-color: rgba(64,255,94,0.24);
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

.lock-chip { font-size: 10px; color: #000000; background-color: #40ff5e; padding: 1px 5px; line-height: 1.4; }
.anchor-band { display: flex; flex-direction: row; align-items: center; justify-content: center; margin-top: 10px; }
.anchor-line { font-size: 10px; color: rgba(64,255,94,0.24); }
.anchor-dot { font-size: 11px; color: rgba(64,255,94,0.72); margin: 0 8px; }
.progress-track { width: 100%; height: 2px; background-color: rgba(64,255,94,0.24); margin-top: 8px; }
.progress-fill { height: 2px; background-color: #40ff5e; }
.progress-label { font-size: 10px; color: rgba(64,255,94,0.48); margin-top: 4px; text-align: center; }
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
