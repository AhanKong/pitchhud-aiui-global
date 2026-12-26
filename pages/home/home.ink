<script def>
{
  "navigationBarTitleText": "PitchHUD"
}
</script>

<script setup>
import wx from 'wx';
import { appName, pageTitles, hintTexts, demoLabels } from '../../config/brand.js';
import { getOutlineCount } from '../../utils/storage.js';
import { moveSelection, isPhantomKey, armPhantomGuard, shouldDedupDirection, shouldDedupAction } from '../../utils/keys.js';

var ENTRY_PROMPTER = { label: '演 · 提纲', desc: '台上翻卡 · 救场带在手边', url: '/pages/prompter/prompter', type: 'prompter' };
var ENTRY_SYNC = { label: '冻 · 同步提纲', desc: '手机 4 位码 · 把练好的冻上眼镜', url: '/pages/sync/sync', type: 'sync' };
var ENTRY_QA = { label: '演 · Q&A 救场', desc: '台上听题 · 三行骨架救场', url: '/pages/qa/qa?from=home', type: 'qa' };
var ENTRIES = [ENTRY_PROMPTER, ENTRY_SYNC, ENTRY_QA];

export default {
  data: {
    appName: appName,
    demoOutline: demoLabels.outline,
    hintHome: hintTexts.home,
    selectedIdx: 0,
    entries: ENTRIES,
    outlineCount: 0,
  },

  onLoad() {
    armPhantomGuard(this);
    this.refreshEntries();
  },

  onShow() {
    armPhantomGuard(this);
    this.refreshEntries();
  },

  refreshEntries() {
    var count = getOutlineCount();
    this.setData({ entries: ENTRIES, outlineCount: count, selectedIdx: this.data.selectedIdx >= ENTRIES.length ? 0 : this.data.selectedIdx });
  },

  onKeyDown(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    if (code === 'ArrowUp' || code === 'ArrowLeft' || code === 'ArrowDown' || code === 'ArrowRight') {
      if (shouldDedupDirection(this, code)) return;
      var idx = moveSelection(this.data.entries, this.data.selectedIdx, code);
      if (idx !== this.data.selectedIdx) {
        this.setData({ selectedIdx: idx });
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
    }
  },

  onKeyUp(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    if (code === 'Enter' || code === 'Space') {
      if (shouldDedupAction(this)) return;
      var entry = this.data.entries[this.data.selectedIdx];
      if (entry && entry.url) {
        wx.navigateTo({ url: entry.url });
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }
    // Backspace: 不拦截，宿主默认退出
  },

  onTapEntry(event) {
    var idx = event.currentTarget ? event.currentTarget.dataset.index : undefined;
    if (typeof idx === 'number' && idx >= 0) {
      var entry = this.data.entries[idx];
      if (entry && entry.url) {
        wx.navigateTo({ url: entry.url });
      }
    }
  },
};
</script>

<page>
  <view class="page-root">
    <view class="title-band">
      <image class="brand-icon" src="/assets/icon.svg" mode="aspectFit"></image>
      <view class="title-text-group">
        <text class="title-main">{{appName}}</text>
        <text class="title-sub" ink:if="{{outlineCount > 0}}">练-冻-演 · 已同步 {{outlineCount}} 份提纲</text>
        <text class="title-sub" ink:if="{{outlineCount === 0}}">{{demoOutline}}</text>
      </view>
    </view>

    <view class="content-band">
      <view class="entry-list">
        <view
          class="entry-row"
          ink:for="{{entries}}"
          ink:key="label"
          data-index="{{index}}"
          bindtap="onTapEntry"
        >
          <view class="entry-marker">
            <view class="entry-marker-bar" ink:if="{{selectedIdx === index}}"></view>
          </view>
          <view class="entry-body">
            <text class="entry-label">{{item.label}}</text>
            <text class="entry-desc">{{item.desc}}</text>
          </view>
          <view class="entry-arrow" ink:if="{{selectedIdx === index}}">
            <text class="entry-arrow-text">›</text>
          </view>
        </view>
      </view>
    </view>

    <view class="hint-band">
      <text class="hint-text">{{hintHome}}</text>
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
  padding: 16px 20px 18px 20px;
  box-sizing: border-box;
  margin: 0 auto;
  align-items: center;
}

.title-band {
  height: 44px;
  width: 100%;
  display: flex;
  flex-direction: row;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.brand-icon {
  width: 24px;
  height: 24px;
  flex-shrink: 0;
  margin-right: 8px;
}

.title-text-group {
  display: flex;
  flex-direction: column;
  justify-content: center;
  align-items: center;
  min-width: 0;
}

.title-main {
  font-size: 16px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.25;
}

.title-sub {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 2px;
}

.content-band {
  flex: 1 1 auto;
  min-height: 0;
  width: 100%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
}

.entry-list {
  display: flex;
  flex-direction: column;
  width: 100%;
  align-items: center;
}

.entry-row {
  display: flex;
  flex-direction: row;
  align-items: center;
  height: 48px;
  width: 100%;
  justify-content: center;
  padding: 0 8px;
  margin-bottom: 4px;
  box-sizing: border-box;
}

.entry-marker {
  width: 4px;
  height: 32px;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  margin-right: 12px;
}

.entry-marker-bar {
  width: 2px;
  height: 32px;
  background-color: #40ff5e;
}

.entry-body {
  flex: 0 1 auto;
  display: flex;
  flex-direction: column;
  align-items: center;
  min-width: 0;
}

.entry-label {
  font-size: 16px;
  font-weight: 500;
  color: rgba(64,255,94,0.72);
  line-height: 1.25;
  text-align: center;
}

.entry-desc {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 2px;
  text-align: center;
}

.entry-arrow {
  width: 16px;
  height: 16px;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.entry-arrow-text {
  font-size: 16px;
  color: #40ff5e;
}

.hint-band {
  height: 40px;
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  padding: 0 12px 8px 12px;
  box-sizing: border-box;
}

.hint-text {
  font-size: 12px;
  text-align: center;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
}
</style>
