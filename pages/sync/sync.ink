<script def>
{
  "navigationBarTitleText": "冻 · 同步提纲"
}
</script>

<script setup>
import wx from 'wx';
import { pageTitles, hintTexts } from '../../config/brand.js';
import { SYNC_BASE_URL, SYNC_CONFIG, normalizeDeckToOutline, isFreezeBundle, normalizeFreezeBundle, mapSyncError } from '../../config/sync.js';
import { saveSyncCode, appendOutline, savePrompterCardIdx, saveFreezeQA } from '../../utils/storage.js';
import { raceTimeout } from '../../utils/guards.js';
import { isPhantomKey, armPhantomGuard, shouldDedupAction, shouldDedupDirection } from '../../utils/keys.js';

// 4 位码同步链路（修复驳回点「配对码内容链路如何使用」）：
// 1. 手机打开 shanji-relay.pages.dev，题干填提纲标题、答案填要点，生成 4 位码
// 2. 眼镜本页 ↑↓ 调数字、Enter 移位，输满 4 位自动拉取
// 3. GET /api/shanji/deck/:code → front→title、answer/trap→points → 存提纲 → 进提词
// 无演示码冒充：拉取失败/错码给中文提示，留在输码态可改码重试

export default {
  data: {
    pageTitle: pageTitles.sync,
    state: 'input', // input | loading | ready | error
    digits: [0, 0, 0, 0],
    slots: [],
    pos: 0,
    message: '输码拉取，或返回先用示例提纲',
    outlineLabel: '',
    hintSync: hintTexts.sync,
    step1: '1 手机打开 shanji-relay.pages.dev',
    step2: '2 题干填标题 · 答案填要点 · 生成4位码',
    step3: '3 眼镜输码 · 冻上眼镜进提词',
  },

  onLoad() {
    armPhantomGuard(this);
    this._renderSlots();
  },

  onShow() {
    armPhantomGuard(this);
    this._renderSlots();
  },

  onHide() {
    this._fetchSeq = (this._fetchSeq || 0) + 1;
  },

  onUnload() {
    this._fetchSeq = (this._fetchSeq || 0) + 1;
  },

  _renderSlots() {
    var self = this;
    var slots = this.data.digits.map(function (n, i) {
      return { text: String(n), active: i === self.data.pos };
    });
    this.setData({ slots: slots });
  },

  _setDigit(delta) {
    var digits = this.data.digits.slice();
    digits[this.data.pos] = (digits[this.data.pos] + delta + 10) % 10;
    this.setData({ digits: digits, state: 'input', message: '输码拉取，或返回先用示例提纲' });
    this._renderSlots();
  },

  _submit() {
    var code = this.data.digits.join('');
    var seq = (this._fetchSeq || 0) + 1;
    this._fetchSeq = seq;
    this.setData({ state: 'loading', message: '拉取中 ' + code + '…' });
    this._fetchDeck(code, seq, 0);
  },

  // 拉取一轮：404/410 码问题不重试；超时/网络/5xx 自动重试一次，仍失败给中文提示
  _fetchDeck(code, seq, attempt) {
    var self = this;
    var url = SYNC_BASE_URL + '/api/shanji/deck/' + code;
    var fetchPromise;
    try {
      fetchPromise = fetch(url, { method: 'GET' });
    } catch (e) {
      this._syncFailed(code, seq, attempt, e, 0);
      return;
    }
    raceTimeout(fetchPromise, SYNC_CONFIG.fetchTimeoutMs, '网络超时，检查连接后重试')
      .then(function (res) {
        if (res && res.ok === false) {
          var mapped = mapSyncError(null, res.status);
          var err = new Error(mapped.message);
          err._syncStatus = res.status;
          err._syncRetryable = mapped.retryable;
          throw err;
        }
        return res.json();
      })
      .then(function (deck) {
        if (self._fetchSeq !== seq) return;
        if (isFreezeBundle(deck)) {
          var frozen = normalizeFreezeBundle(deck);
          if (!frozen) throw new Error('冻结包校验失败，手机端重新生成');
          appendOutline(frozen.cards);
          saveFreezeQA(frozen.qa);
          saveSyncCode(code);
          savePrompterCardIdx(0);
          self.setData({
            state: 'ready',
            message: '冻好了：' + frozen.deckName,
            outlineLabel: '已拉取 ' + frozen.cards.length + ' 张提纲卡 · '
              + frozen.qa.length + ' 张QA救场卡 · Enter 开演',
          });
          return;
        }
        var normalized = normalizeDeckToOutline(deck);
        if (!normalized) throw new Error('提纲格式不对，手机端重新生成');
        appendOutline(normalized.cards);
        saveSyncCode(code);
        savePrompterCardIdx(0);
        self.setData({
          state: 'ready',
          message: '同步成功：' + normalized.deckName,
          outlineLabel: '已拉取 ' + normalized.cards.length + ' 张提纲卡 · Enter 开演',
        });
      })
      .catch(function (err) {
        self._syncFailed(code, seq, attempt, err, (err && err._syncStatus) || 0);
      });
  },

  _syncFailed(code, seq, attempt, err, status) {
    if (this._fetchSeq !== seq) return;
    var mapped = mapSyncError(err, status);
    var retryable = (err && typeof err._syncRetryable === 'boolean') ? err._syncRetryable : mapped.retryable;
    if (retryable && attempt < 1) {
      this.setData({ state: 'loading', message: '网络不稳，自动重试中…' });
      this._fetchDeck(code, seq, attempt + 1);
      return;
    }
    this.setData({
      state: 'error',
      message: mapped.message,
      outlineLabel: '改码后 Enter 重新拉取',
    });
  },

  onKeyDown(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';
    if (code === 'ArrowUp' || code === 'ArrowDown' || code === 'ArrowLeft' || code === 'ArrowRight') {
      if (this.data.state !== 'loading') {
        if (shouldDedupDirection(this, code)) return;
        if (code === 'ArrowUp') this._setDigit(1);
        else if (code === 'ArrowDown') this._setDigit(-1);
        else if (code === 'ArrowLeft' && this.data.pos > 0) {
          this.setData({ pos: this.data.pos - 1 });
          this._renderSlots();
        } else if (code === 'ArrowRight' && this.data.pos < 3) {
          this.setData({ pos: this.data.pos + 1 });
          this._renderSlots();
        }
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
    }
  },

  onKeyUp(event) {
    if (isPhantomKey(this)) return;
    var code = (event && event.code) || '';

    if (code === 'Enter' || code === 'Space') {
      if (shouldDedupAction(this)) return;
      if (this.data.state === 'ready') {
        wx.navigateTo({ url: '/pages/prompter/prompter' });
      } else if (this.data.state !== 'loading') {
        if (this.data.pos < 3) {
          this.setData({ pos: this.data.pos + 1 });
          this._renderSlots();
        } else {
          this._submit();
        }
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }

    if (code === 'Backspace') {
      if (this.data.state !== 'loading' && this.data.pos > 0 && this.data.state !== 'ready') {
        this.setData({ pos: this.data.pos - 1, state: 'input' });
        this._renderSlots();
      } else {
        wx.navigateBack();
      }
      if (event && typeof event.preventDefault === 'function') event.preventDefault();
      return;
    }
  },

  // 模拟器鼠标：点数字格 +1 并选中，点确认区移位/拉取/进提词
  onTapSlot(event) {
    var idx = event.currentTarget ? event.currentTarget.dataset.index : undefined;
    if (typeof idx !== 'number' || this.data.state === 'loading') return;
    this.setData({ pos: idx });
    this._setDigit(1);
  },

  onTapConfirm() {
    if (this.data.state === 'ready') {
      wx.navigateTo({ url: '/pages/prompter/prompter' });
    } else if (this.data.state !== 'loading') {
      if (this.data.pos < 3) {
        this.setData({ pos: this.data.pos + 1 });
        this._renderSlots();
      } else {
        this._submit();
      }
    }
  },
};
</script>

<page>
  <view class="page-root">
    <view class="title-band">
      <text class="title-main">{{pageTitle}}</text>
    </view>

    <view class="content-band">
      <view class="steps">
        <text class="step-text">{{step1}}</text>
        <text class="step-text">{{step2}}</text>
        <text class="step-text">{{step3}}</text>
      </view>

      <view class="slot-row">
        <view
          class="slot"
          ink:for="{{slots}}"
          ink:key="index"
          data-index="{{index}}"
          bindtap="onTapSlot"
        >
          <text class="slot-text" ink:if="{{item.active}}">{{item.text}}</text>
          <text class="slot-text-dim" ink:if="{{!item.active}}">{{item.text}}</text>
          <view class="slot-bar" ink:if="{{item.active}}"></view>
        </view>
      </view>

      <view class="message-band" bindtap="onTapConfirm">
        <text class="message-text">{{message}}</text>
        <text class="message-hint" ink:if="{{outlineLabel}}">{{outlineLabel}}</text>
      </view>
    </view>

    <view class="hint-band">
      <text class="hint-text">{{hintSync}}</text>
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
  padding: 12px 24px 18px 24px;
  box-sizing: border-box;
  margin: 0 auto;
}

.title-band {
  height: 36px;
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}

.title-main {
  font-size: 16px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.25;
  text-align: center;
}

.content-band {
  flex: 1 1 auto;
  min-height: 0;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
}

.steps {
  display: flex;
  flex-direction: column;
  align-items: center;
  margin-bottom: 14px;
}

.step-text {
  font-size: 12px;
  color: rgba(64,255,94,0.72);
  line-height: 1.5;
  text-align: center;
}

.slot-row {
  display: flex;
  flex-direction: row;
  align-items: center;
  justify-content: center;
}

.slot {
  width: 52px;
  height: 64px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  margin: 0 6px;
}

.slot-text {
  font-size: 30px;
  font-weight: 500;
  color: #40ff5e;
  line-height: 1.15;
  font-family: monospace;
}

.slot-text-dim {
  font-size: 30px;
  color: rgba(64,255,94,0.48);
  line-height: 1.15;
  font-family: monospace;
}

.slot-bar {
  width: 32px;
  height: 2px;
  background-color: #40ff5e;
  margin-top: 4px;
}

.message-band {
  display: flex;
  flex-direction: column;
  align-items: center;
  margin-top: 12px;
  min-height: 40px;
}

.message-text {
  font-size: 13px;
  color: #40ff5e;
  line-height: 1.4;
  text-align: center;
}

.message-hint {
  font-size: 10px;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
  margin-top: 4px;
  text-align: center;
}

.hint-band {
  height: 40px;
  width: 100%;
  display: flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
  padding: 0 24px 10px 24px;
  box-sizing: border-box;
}

.hint-text {
  font-size: 13px;
  width: 100%;
  text-align: center;
  color: rgba(64,255,94,0.48);
  line-height: 1.35;
}
</style>
