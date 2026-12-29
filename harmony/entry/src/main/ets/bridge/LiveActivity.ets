import { liveViewManager } from '@kit.LiveViewKit';
import { wantAgent, WantAgent, common } from '@kit.AbilityKit';
import { commonEventManager, BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeEmitter } from './BridgeTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneLiveView';
const BUNDLE_NAME: string = 'com.melune.player';

/** 实况窗 id：由应用自己生成，同一时刻只能有一个 */
const LIVE_ID: number = 20260225;

/** 关联服务按钮通过公共事件回到应用内（不拉起 UI） */
const ACTION_PLAY_PAUSE: string = 'com.melune.player.action.PLAY_PAUSE';
const ACTION_NEXT: string = 'com.melune.player.action.NEXT';
const ACTION_PREV: string = 'com.melune.player.action.PREV';
const ACTION_FAVORITE: string = 'com.melune.player.action.FAVORITE';

/**
 * 实况窗（Live View Kit）。
 *
 * 卡片结构：
 *   固定区  → 歌名
 *   固定区下 → 当前歌词（没有歌词时退化显示歌手）
 *   辅助区  → 播放中 / 已暂停
 *   胶囊    → 状态栏里显示 歌名 + 歌词
 *   服务按钮 → 上一首 / 播放暂停 / 下一首（SEND_COMMON_EVENT，不打断当前界面）
 *   点卡片  → START_ABILITY 带 melune_open=nowplaying 拉起 App 并进播放页（歌词+控件）
 *
 * 注意：实况窗受华为"实况窗服务权益"管控（AGC → 项目设置 → 开放能力管理 → 实况窗服务申请，
 * 通过后要重新生成 Profile 再重新打包）。未开通时 isLiveViewEnabled() 返回 false，
 * 或 startLiveView 抛 1003500005；这里全部降级成"只记日志、不影响播放"。
 */
export class LiveActivity {
  private context: common.UIAbilityContext | null = null;
  private emitter: BridgeEmitter | null = null;
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private started: boolean = false;
  private eventName: string = '';
  private sequence: number = 0;
  private title: string = '';
  private artist: string = '';
  private lyric: string = '';
  private playing: boolean = false;
  private starting: boolean = false;
  private lastUpdateAt: number = 0;
  private nextRetryAt: number = 0;
  /** 更新被流控挡下时挂一个尾随更新，保证最后一行歌词不会被丢掉 */
  private updatePending: boolean = false;
  private updateTimer: number = -1;
  /** updateLiveView 连续被拒次数：攒够了就判定这个实况窗已失效，允许重建 */
  private failStreak: number = 0;
  /** 重建退避：从 20s 起步倍增，最长 5 分钟（一次失败就死等 5 分钟是之前"歌词不滚"的元凶之一） */
  private retryDelayMs: number = 20000;

  attach(context: common.UIAbilityContext, emitter: BridgeEmitter): void {
    this.context = context;
    this.emitter = emitter;
    void this.ensureSubscriber();
  }

  private async ensureSubscriber(): Promise<void> {
    if (this.subscriber !== null) {
      return;
    }
    try {
      const info: commonEventManager.CommonEventSubscribeInfo = {
        events: [ACTION_PLAY_PAUSE, ACTION_NEXT, ACTION_PREV, ACTION_FAVORITE]
      };
      const subscriber: commonEventManager.CommonEventSubscriber =
        await commonEventManager.createSubscriber(info);
      commonEventManager.subscribe(subscriber,
        (err: BusinessError, data: commonEventManager.CommonEventData) => {
          if (err) {
            hilog.warn(DOMAIN, TAG, 'common event error: %{public}s', err.message);
            return;
          }
          const action: string = data.event;
          let command: string = '';
          if (action === ACTION_NEXT) {
            command = 'next';
          } else if (action === ACTION_PREV) {
            command = 'previous';
          } else if (action === ACTION_PLAY_PAUSE) {
            command = 'toggle';
          } else if (action === ACTION_FAVORITE) {
            command = 'toggleFavorite';
          }
          if (command.length === 0) {
            return;
          }
          hilog.info(DOMAIN, TAG, 'live view button %{public}s', command);
          const emitter = this.emitter;
          if (emitter !== null) {
            emitter.emit('EchoPlayer', 'mediaCommand', JSON.stringify({ command: command }));
          }
        });
      this.subscriber = subscriber;
      hilog.info(DOMAIN, TAG, 'live view button subscriber ready');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'createSubscriber failed: %{public}s', err.message);
    }
  }

  /** 切歌：重建内容（歌词清空、按钮状态重置） */
  async onTrack(title: string, artist: string, playing: boolean): Promise<void> {
    this.title = title;
    this.artist = artist;
    this.lyric = '';
    this.playing = playing;
    // 换歌是"重新来一次"的最好时机：清掉退避与失败计数，
    // 否则上一首留下的 5 分钟退避会让新歌的实况窗一直不出现。
    this.nextRetryAt = 0;
    this.retryDelayMs = 20000;
    this.failStreak = 0;
    await this.refresh();
  }

  async onLyric(text: string): Promise<void> {
    if (this.lyric === text) {
      return;
    }
    this.lyric = text;
    await this.refresh();
  }

  async onPlayState(playing: boolean): Promise<void> {
    if (this.playing === playing) {
      return;
    }
    this.playing = playing;
    await this.refresh();
  }

  /**
   * 兜底补曲目信息。
   * Web 端只在部分播放链路推 metadata（本地文件走 LocalAudioHandler 时经常不推），
   * 没有歌名 start() 会直接 return —— 表现就是"实况窗整个不见了"。
   * 歌词在推说明这首歌确实在播，用播放器侧的歌名补上即可。
   */
  ensureTrack(title: string, artist: string, playing: boolean): void {
    if (title.length === 0 && artist.length === 0) {
      return;
    }
    if (title === this.title && artist === this.artist && playing === this.playing) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'ensureTrack %{public}s / %{public}s', title, artist);
    this.title = title;
    this.artist = artist;
    this.playing = playing;
    this.nextRetryAt = 0;
    void this.refresh();
  }

  private async refresh(): Promise<void> {
    await this.flushUpdate();
  }

  private async flushUpdate(): Promise<void> {
    if (!this.started) {
      // 起不来就退避，别跟着歌词一秒重试几次（既刷日志也会被流控）
      if (Date.now() < this.nextRetryAt) {
        return;
      }
      await this.start();
      return;
    }
    // 更新有流控（单应用每秒有限次）。命中窗口时**不能直接丢**：
    // 丢掉的那次往往就是歌词最后一行，表现为"实况窗歌词停住不滚"。
    const now: number = Date.now();
    if (now - this.lastUpdateAt >= 350 && this.updateTimer !== -1) {
      // 窗口已过但尾随定时器还没跑（后台被冻结时会这样），先解开它，直接更新
      clearTimeout(this.updateTimer);
      this.updateTimer = -1;
      this.updatePending = false;
    }
    if (now - this.lastUpdateAt < 350) {
      this.scheduleTrailing(350 - (now - this.lastUpdateAt));
      return;
    }
    this.lastUpdateAt = now;
    this.sequence += 1;
    try {
      const view: liveViewManager.LiveView = await this.buildLiveView(this.sequence);
      const result: liveViewManager.LiveViewResult = await liveViewManager.updateLiveView(view);
      if (result.resultCode === 0) {
        if (this.failStreak > 0) {
          hilog.info(DOMAIN, TAG, 'live view update recovered after %{public}d fails', this.failStreak);
        }
        this.failStreak = 0;
        return;
      }
      hilog.warn(DOMAIN, TAG, 'updateLiveView result=%{public}d %{public}s',
        result.resultCode, result.message);
      this.onUpdateRejected();
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'updateLiveView failed code=%{public}d %{public}s', err.code, err.message);
      this.onUpdateRejected();
    }
  }

  /** 窗口内挂一个尾随更新，窗口结束后把最新内容补齐 */
  private scheduleTrailing(delayMs: number): void {
    this.updatePending = true;
    if (this.updateTimer !== -1) {
      return;
    }
    const wait: number = delayMs > 30 ? delayMs : 30;
    this.updateTimer = setTimeout(() => {
      this.updateTimer = -1;
      if (!this.updatePending) {
        return;
      }
      this.updatePending = false;
      void this.flushUpdate();
    }, wait);
  }

  /**
   * 更新被拒 / 抛异常：系统可能已经把这个实况窗判死（被划掉、被清理、sequence 断档），
   * 残留的旧卡片会一直显示旧歌词。连续几次失败就允许重建，别让用户干等 5 分钟。
   */
  private onUpdateRejected(): void {
    this.failStreak += 1;
    if (this.failStreak < 3) {
      return;
    }
    hilog.warn(DOMAIN, TAG, 'live view stale, rebuild now');
    this.failStreak = 0;
    this.started = false;
    this.sequence = 0;
    this.eventName = '';
    this.nextRetryAt = 0;
  }

  private async start(): Promise<void> {
    if (this.starting || this.title.length === 0) {
      return;
    }
    this.starting = true;
    try {
      const enabled: boolean = await liveViewManager.isLiveViewEnabled()
        .catch((error: BusinessError) => {
          hilog.warn(DOMAIN, TAG, 'isLiveViewEnabled failed code=%{public}d %{public}s',
            error.code, error.message);
          return false;
        });
      if (!enabled) {
        hilog.warn(DOMAIN, TAG, 'live view disabled (no entitlement or user switch off)');
        this.nextRetryAt = Date.now() + 60000;
        return;
      }
      // 上一轮可能留下了一个"还在但已停止更新"的实况窗：直接 start 会被系统以
      // "已存在"拒绝，三个场景候选全失败后旧卡片继续挂在锁屏上显示旧歌词。
      // 先按旧 event 清一次再重试，这是"歌词不滚"最常见的一种死法。
      await this.tryStopResidual();
      // 场景准入清单目前没有"音乐播放"，先按"进度展示"试探；
      // 权益未开通时传什么都会失败，这里逐个试并把系统返回码打出来，便于定位。
      const candidates: string[] = ['PROGRESS', 'TIMER', 'WORKOUT'];
      for (const candidate of candidates) {
        try {
          const view: liveViewManager.LiveView = await this.buildLiveViewWithEvent(candidate, 1);
          const result: liveViewManager.LiveViewResult = await liveViewManager.startLiveView(view);
          hilog.info(DOMAIN, TAG, 'startLiveView(%{public}s) result=%{public}d %{public}s',
            candidate, result.resultCode, result.message);
          if (result.resultCode === 0) {
            this.started = true;
            this.eventName = candidate;
            this.sequence = 1;
            this.lastUpdateAt = Date.now();
            this.retryDelayMs = 20000;
            hilog.info(DOMAIN, TAG, 'live view started (%{public}s)', candidate);
            return;
          }
        } catch (error) {
          const err: BusinessError = error as BusinessError;
          hilog.warn(DOMAIN, TAG, 'startLiveView(%{public}s) failed code=%{public}d %{public}s',
            candidate, err.code, err.message);
        }
      }
      this.nextRetryAt = Date.now() + this.retryDelayMs;
      this.retryDelayMs = this.retryDelayMs * 2 > 300000 ? 300000 : this.retryDelayMs * 2;
    } finally {
      this.starting = false;
    }
  }

  /** start 前清掉上一轮残留的实况窗（不存在时这里会报错，忽略即可） */
  private async tryStopResidual(): Promise<void> {
    if (this.sequence === 0 && this.eventName.length === 0) {
      return;
    }
    try {
      const eventName: string = this.eventName.length > 0 ? this.eventName : 'PROGRESS';
      const view: liveViewManager.LiveView = await this.buildLiveViewWithEvent(eventName, this.sequence + 1);
      await liveViewManager.stopLiveView(view);
      hilog.info(DOMAIN, TAG, 'residual live view cleared');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'no residual live view (%{public}d)', err.code);
    }
    this.sequence = 0;
    this.eventName = '';
  }

  async stop(): Promise<void> {
    if (!this.started) {
      return;
    }
    this.sequence += 1;
    try {
      const view: liveViewManager.LiveView = await this.buildLiveView(this.sequence);
      await liveViewManager.stopLiveView(view);
      hilog.info(DOMAIN, TAG, 'stopLiveView ok');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'stopLiveView failed code=%{public}d %{public}s', err.code, err.message);
    }
    this.started = false;
    this.sequence = 0;
    this.eventName = '';
    this.failStreak = 0;
    this.retryDelayMs = 20000;
  }

  /** 诊断：实况窗当前状态（hilog 抓不到时写进 player_diag 用） */
  stateText(): string {
    const left: number = this.nextRetryAt - Date.now();
    const retryIn: number = left > 0 ? Math.ceil(left / 1000) : 0;
    return `started=${this.started} seq=${this.sequence} ev=${this.eventName.length > 0 ? this.eventName : '-'} retryIn=${retryIn}s fail=${this.failStreak}`;
  }

  private async buildLiveView(sequence: number): Promise<liveViewManager.LiveView> {
    const eventName: string = this.eventName.length > 0 ? this.eventName : 'PROGRESS';
    return await this.buildLiveViewWithEvent(eventName, sequence);
  }

  private async buildLiveViewWithEvent(eventName: string,
    sequence: number): Promise<liveViewManager.LiveView> {
    const primary: liveViewManager.PrimaryData = {
      title: this.clip(this.title, 24),
      content: this.buildContent(),
      extensionData: this.buildAuxiliary(),
      keepTime: 300
    };
    await this.attachActions(primary);
    const liveView: liveViewManager.LiveView = {
      id: LIVE_ID,
      event: eventName,
      sequence: sequence,
      isMute: true,
      liveViewData: {
        primary: primary,
        capsule: this.buildCapsule()
      }
    };
    return liveView;
  }

  private buildContent(): Array<liveViewManager.RichText> {
    const lyricLine: string = this.lyric.length > 0 ? this.lyric : this.artist;
    const content: Array<liveViewManager.RichText> = [{ text: this.clip(lyricLine, 30) }];
    return content;
  }

  private buildAuxiliary(): liveViewManager.ExtensionData {
    const auxiliary: liveViewManager.ExtensionData = {
      text: this.playing ? '播放中' : '已暂停',
      type: liveViewManager.ExtensionType.EXTENSION_TYPE_COMMON_TEXT
    };
    return auxiliary;
  }

  private buildCapsule(): liveViewManager.TextCapsule {
    const capsule: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: 1,
      // 胶囊图标是必填项：字符串形式只认 /resources/rawfile 里的文件名
      icon: 'liveview_icon.png',
      title: this.clip(this.title, 20),
      content: this.clip(this.lyric.length > 0 ? this.lyric : this.artist, 20),
      backgroundColor: '#FF6C7BFF'
    };
    return capsule;
  }

  /** clickAction / 服务按钮都是 WantAgent，构造失败就不带，不影响卡片主体 */
  private async attachActions(primary: liveViewManager.PrimaryData): Promise<void> {
    try {
      primary.clickAction = await this.buildStartAgent();
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'clickAction agent failed: %{public}s', err.message);
    }
    try {
      const playName: string = this.playing ? '暂停' : '播放';
      const buttons: Array<liveViewManager.ServiceButton> = [
        { name: '上一首', clickAction: await this.buildCommonEventAgent(ACTION_PREV, 3001) },
        { name: playName, clickAction: await this.buildCommonEventAgent(ACTION_PLAY_PAUSE, 3002) },
        { name: '下一首', clickAction: await this.buildCommonEventAgent(ACTION_NEXT, 3003) }
      ];
      const layout: liveViewManager.LayoutData = {
        layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_DEFAULT,
        serviceButtons: buttons,
        isServiceButtonsDisplayed: true
      };
      primary.layoutData = layout;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'service buttons failed: %{public}s', err.message);
    }
  }

  private async buildStartAgent(): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: BUNDLE_NAME,
          abilityName: 'EntryAbility',
          parameters: { melune_open: 'nowplaying' }
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 4101,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private async buildCommonEventAgent(action: string, requestCode: number): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: BUNDLE_NAME,
          action: action
        }
      ],
      actionType: wantAgent.OperationType.SEND_COMMON_EVENT,
      requestCode: requestCode,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private clip(text: string, max: number): string {
    if (text.length <= max) {
      return text;
    }
    return `${text.substring(0, max - 1)}…`;
  }
}
