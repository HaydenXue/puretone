import { liveViewManager } from '@kit.LiveViewKit';
import { wantAgent, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0D00;
const TAG: string = 'MeluneLiveView';
const BUNDLE_NAME: string = 'com.melune.player';

/** 实况窗 id：由应用自己生成，同一时刻只能有一个 */
const LIVE_ID: number = 20261230;

/**
 * 自建实况窗总开关（运行时可切，默认**开**，对齐 2.9 的实况窗歌词体验）。
 *
 * 2.9 那版的实况窗是唯一能把「歌名 + 当前歌词」真正摆到状态栏胶囊和锁屏卡片上的通道：
 * 系统媒体胶囊只认 AVMetadata.title/subtitle，歌词能不能滚取决于系统版本，
 * 而自建实况窗的 primary.content / capsule.content 由我们自己逐句写，稳定可控。
 *
 * 代价（r36–r42 实测过）：自建成功时状态栏会并排出现两枚胶囊——系统媒体胶囊 ♪
 * 和我们的实况窗胶囊。用户在设置页「实况窗歌词卡片」里可以把这条链关掉，
 * 退回只有系统胶囊（副行走 subtitle）的形态。
 *
 * 失败处理按 2.9 的经验来：1003500006「already exists」多半是*上一轮进程*留下的
 * 残卡，不是系统托管 —— 先按 sequence 清残留再重试，别一撞见就永久放弃
 * （r50 就是把它误判成「系统托管」，把整条链路关了 40 多个版本）。
 */
const DEFAULT_SELF_LIVE_VIEW: boolean = true;

/** 连续暂停多久就把实况窗收掉（毫秒）。用户报过「暂停以后卡一直挂着不走」 */
const PAUSE_HOLD_MS: number = 120000;

/**
 * 两次 updateLiveView 的最小间隔。
 * 原来是 350ms：一句歌词一变就重发整包卡，而且包里的 4 个 WantAgent 是每次现建的
 * （getWantAgent 是跨进程调用），SystemUI 收到就整卡重建，卡上的歌词表现为「不停闪动」。
 * 现在 WantAgent 只建一次（见 attachActions），这里是 1s 心跳：既让胶囊保持展开，
 * 又不会把歌词刷成逐帧重绘。
 */
const LIVE_UPDATE_GAP_MS: number = 1000;

/**
 * 服务按钮走公共事件回到应用内。
 * 这里刻意**复用桌面卡片那四个动作名**：卡片的公共事件订阅者已经在 App 里跑着，
 * 实况窗再单独订阅一次会让「下一首」被处理两遍（跳两首）。
 */
const ACTION_PLAY_PAUSE: string = 'com.melune.player.action.PLAY_PAUSE';
const ACTION_NEXT: string = 'com.melune.player.action.NEXT';
const ACTION_PREV: string = 'com.melune.player.action.PREV';

/**
 * 实况窗（Live View Kit）。
 *
 * 卡片结构：
 *   固定区   → 歌名
 *   固定区下 → 当前歌词（没有歌词时退化显示歌手）
 *   辅助区   → 播放中 / 已暂停
 *   胶囊     → 状态栏里显示 歌名 + 歌词
 *   服务按钮 → 上一首 / 播放暂停 / 下一首（SEND_COMMON_EVENT，不拉起 UI、不打断当前界面）
 *   点卡片   → START_ABILITY 带 melune_open=nowplaying 拉起 App 并进播放页
 *
 * 权益说明（AGC 回复）：播控类应用只要接入了 AVSession Kit，系统会给音视频场景
 * 同步开放实况窗能力，不需要单独申请。未开通 / 用户关掉实况窗时
 * isLiveViewEnabled() 返回 false 或 startLiveView 抛 1003500005，
 * 这里全部降级成「只记日志，不影响播放」。
 */
export class MeluneLiveView {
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
  /** 重建退避：从 20s 起步倍增，最长 5 分钟 */
  private retryDelayMs: number = 20000;
  /**
   * 系统已经替这个应用挂了一个实况窗（接入了 AVSession 的播控类应用，
   * 系统会自动为音视频场景建实况窗；此时自建会被 1003500006 拒掉）。
   * 一旦判定为系统托管，本进程内不再尝试，免得状态栏出现两个胶囊。
   */
  private systemOwned: boolean = false;
  /** 老版本残留的自建实况窗只清一次 */
  private purgedStale: boolean = false;
  /** 运行时可切的「自建实况窗」开关（设置页「实况窗歌词卡片」） */
  private selfEnabled: boolean = DEFAULT_SELF_LIVE_VIEW;
  /** 1003500006 只清一次残卡：清完还撞到才认定系统托管 */
  private staleCleared: boolean = false;
  /** 暂停计时器：连续暂停太久就自动收卡 */
  private pauseHoldTimer: number = -1;
  /**
   * 点击/服务按钮的 WantAgent 只建一次。
   * 以前每次 update 都现建 4 个 WantAgent：getWantAgent 是跨进程调用，350ms 一次会让
   * SystemUI 整卡重建，卡上的歌词看着就是一直在闪。
   */
  private agentClick: WantAgent | undefined = undefined;
  private agentPrev: WantAgent | undefined = undefined;
  private agentPlay: WantAgent | undefined = undefined;
  private agentNext: WantAgent | undefined = undefined;
  /** 最近一次真正发出去的可见内容签名：没变就别再 update（也省得系统重绘） */
  private contentSig: string = '';

  /** 设置页切换「实况窗歌词卡片」：关掉立刻收卡，打开立刻按当前歌重建 */
  setSelfEnabled(enabled: boolean): void {
    if (this.selfEnabled === enabled) {
      return;
    }
    this.selfEnabled = enabled;
    if (!enabled) {
      this.stop();
      return;
    }
    // 重新打开：清掉失败计数与退避，让新卡马上能起
    this.nextRetryAt = 0;
    this.retryDelayMs = 20000;
    this.failStreak = 0;
    this.systemOwned = false;
    if (this.title.length > 0) {
      this.refresh();
    }
  }

  isSelfEnabled(): boolean {
    return this.selfEnabled;
  }

  /** 切歌：重建内容（歌词清空、退避清零，否则上一首留下的退避会让新歌的实况窗不出现） */
  onTrack(title: string, artist: string, playing: boolean): void {
    if (!this.selfEnabled) {
      return;
    }
    if (title.length === 0) {
      // 没有歌名 start() 会直接 return，等于实况窗永远不出现
      return;
    }
    if (title === this.title && artist === this.artist && playing === this.playing) {
      return;
    }
    this.title = title;
    this.artist = artist;
    this.lyric = '';
    this.playing = playing;
    this.nextRetryAt = 0;
    this.retryDelayMs = 20000;
    this.failStreak = 0;
    // 切歌一律重新计时：上一首留下的暂停计时不能把新歌的卡收掉
    this.cancelPauseHold();
    this.refresh();
  }

  /**
   * 兜底同步当前曲目：只改歌名/歌手，不动播放态、不重置退避。
   *
   * loadAndPlay 之外的路径（冷启恢复上一首、从迷你条续播、卡片点播放）不会走
   * readMetadata，胶囊就会一直显示更早那首歌 —— 表现为「胶囊和现在放的歌串台」。
   * 通道层每帧都会调这里，歌名没变就立刻返回，开销可忽略。
   */
  ensureTrack(title: string, artist: string): void {
    if (!this.selfEnabled || title.length === 0) {
      return;
    }
    if (title === this.title && artist === this.artist) {
      return;
    }
    this.title = title;
    this.artist = artist;
    this.lyric = '';
    this.nextRetryAt = 0;
    this.retryDelayMs = 20000;
    this.failStreak = 0;
    this.refresh();
  }

  onLyric(text: string): void {
    if (!this.selfEnabled) {
      return;
    }
    if (this.lyric === text) {
      return;
    }
    this.lyric = text;
    if (!this.started) {
      // 歌词先到、歌名还没到：记着，等 onTrack 一起起
      return;
    }
    this.refresh();
  }

  onPlayState(playing: boolean): void {
    if (!this.selfEnabled) {
      return;
    }
    if (this.playing === playing) {
      return;
    }
    this.playing = playing;
    if (!this.started && this.title.length === 0) {
      return;
    }
    // 暂停久了就把卡收掉：实况窗 keepTime 只作用于「已经结束」的卡，
    // 一直不 stop 的卡会像钉子一样挂在状态栏/锁屏上 —— 就是用户说的「实况窗残留」。
    if (playing) {
      this.cancelPauseHold();
    } else {
      this.armPauseHold();
    }
    this.refresh();
  }

  /** 连续暂停 2 分钟就自动收卡，期间一恢复播放立刻取消 */
  private armPauseHold(): void {
    this.cancelPauseHold();
    this.pauseHoldTimer = setTimeout(() => {
      this.pauseHoldTimer = -1;
      if (this.playing) {
        return;
      }
      hilog.info(DOMAIN, TAG, 'paused too long, collapse live view');
      this.stop();
    }, PAUSE_HOLD_MS);
  }

  private cancelPauseHold(): void {
    if (this.pauseHoldTimer === -1) {
      return;
    }
    clearTimeout(this.pauseHoldTimer);
    this.pauseHoldTimer = -1;
  }

  /** 冷启动清一次上个进程/上个版本留下自建实况窗（自建已禁用，只做残留清理） */
  purgeResidual(): void {
    this.purgeStaleAsync().catch((error: BusinessError) => {
      hilog.info(DOMAIN, TAG, 'purge stale failed code=%{public}d', error.code);
    });
  }

  /**
   * 清掉上个进程留在状态栏上的旧胶囊。
   *
   * r101 及以前只拿 sequence=1 撞一次 stopLiveView，序列号对不上就静默失败 ——
   * 这就是用户反复看到的「实况窗残留」：App 被杀/重装后，状态栏还挂着上一首的
   * 歌名和旧歌词，而新进程因为「已经存在一张卡」既起不了新卡也清不掉旧卡。
   * 现在从小往大把 1..8 号序列挨个 stop 一遍（序列号未知，只能试），
   * 命中即停，间隔 120ms 避开每秒次数限流。
   */
  private async purgeStaleAsync(): Promise<void> {
    if (this.purgedStale) {
      return;
    }
    this.purgedStale = true;
    // sequence 是「版本号」，stop/update 的新版本号必须大于当前版本号，
    // 所以盲猜 1..8 永远对不上（r101 的 purge 就是这样静默失败的）。
    // 正确姿势：先用 getActiveLiveView 把活着那张卡的版本号读出来，再加一。
    const cur: number = await this.probeActiveSequence();
    if (cur <= 0) {
      hilog.info(DOMAIN, TAG, 'purge stale: no active live view');
      return;
    }
    hilog.info(DOMAIN, TAG, 'purge stale: active seq=%{public}d', cur);
    try {
      const code: number = await this.staleStopProbe(cur + 1);
      hilog.info(DOMAIN, TAG, 'purge stale stop result=%{public}d', code);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'purge stale stop code=%{public}d', err.code);
    }
  }

  /** 读出当前活着的实况窗版本号；没有卡（1003500009）或版本号无效时返回 0 */
  private async probeActiveSequence(): Promise<number> {
    try {
      const view: liveViewManager.LiveView = await liveViewManager.getActiveLiveView(LIVE_ID);
      const seq: number | undefined = view.sequence;
      if (typeof seq === 'number' && seq > 0 && seq !== 4294967295) {
        return seq;
      }
      return 0;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'probe active live view code=%{public}d', err.code);
      return 0;
    }
  }

  /** 残卡清理用的最小卡片：不带 WantAgent（省得要 8 次构造），只要能对上 id+sequence 就行 */
  private async staleStopProbe(sequence: number): Promise<number> {
    const view: liveViewManager.LiveView = {
      id: LIVE_ID,
      event: 'PROGRESS',
      sequence: sequence,
      isMute: true,
      liveViewData: {
        primary: { title: '-', content: [{ text: '-' }], keepTime: 1 }
      }
    };
    const result: liveViewManager.LiveViewResult = await liveViewManager.stopLiveView(view);
    return result.resultCode;
  }

  /** 诊断串：写进 hilog 便于排查「胶囊不出现 / 歌词不滚」 */
  stateText(): string {    const left: number = this.nextRetryAt - Date.now();
    const retryIn: number = left > 0 ? Math.ceil(left / 1000) : 0;
    const ev: string = this.eventName.length > 0 ? this.eventName : '-';
    return `started=${this.started} seq=${this.sequence} ev=${ev} retryIn=${retryIn}s fail=${this.failStreak}`;
  }

  private refresh(): void {
    this.flushUpdate();
  }

  private async flushUpdate(): Promise<void> {
    if (!this.started) {
      if (Date.now() < this.nextRetryAt) {
        return;
      }
      await this.start();
      return;
    }
    // 更新有流控（单应用每秒有限次）。命中窗口时不能直接丢：
    // 丢掉的那次往往就是最后一行歌词，表现为「实况窗歌词停住不滚」。
    const now: number = Date.now();
    if (now - this.lastUpdateAt >= LIVE_UPDATE_GAP_MS && this.updateTimer !== -1) {
      clearTimeout(this.updateTimer);
      this.updateTimer = -1;
      this.updatePending = false;
    }
    if (now - this.lastUpdateAt < LIVE_UPDATE_GAP_MS) {
      this.scheduleTrailing(LIVE_UPDATE_GAP_MS - (now - this.lastUpdateAt));
      return;
    }
    this.lastUpdateAt = now;
    this.sequence += 1;
    hilog.info(DOMAIN, TAG, 'update seq=%{public}d line=%{public}s playing=%{public}s',
      this.sequence, this.clip(this.lyric, 24), `${this.playing}`);
    try {
      const view: liveViewManager.LiveView = await this.buildLiveView(this.sequence);
      const result: liveViewManager.LiveViewResult = await liveViewManager.updateLiveView(view);
      if (result.resultCode === 0) {
        if (this.failStreak > 0) {
          hilog.info(DOMAIN, TAG, 'update recovered after %{public}d fails', this.failStreak);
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
      this.flushUpdate();
    }, wait);
  }

  /**
   * 更新被拒：系统可能已经把这个实况窗判死（被划掉、被清理、sequence 断档），
   * 残留的旧卡片会一直显示旧歌词。连续几次失败就允许重建。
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
    if (this.starting || this.systemOwned || this.title.length === 0) {
      return;
    }
    if (!this.selfEnabled) {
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
        hilog.warn(DOMAIN, TAG, 'live view disabled (entitlement / user switch)');
        this.nextRetryAt = Date.now() + 60000;
        return;
      }
      const ok: boolean = await this.tryStart();
      if (ok) {
        return;
      }
      // 全部失败：正常退避（每次倍增，最长 5 分钟）
      this.nextRetryAt = Date.now() + this.retryDelayMs;
      const doubled: number = this.retryDelayMs * 2;
      this.retryDelayMs = doubled > 300000 ? 300000 : doubled;
    } finally {
      this.starting = false;
    }
  }

  /**
   * 逐个事件试探建胶囊。
   * 以前在建之前先「猜 sequence」清残留：连着几十次 stopLiveView 会直接把
   * startLiveView 打成 1003500008（每秒次数超限），于是胶囊永远起不来。
   * 现在先用 seq=1 直接 start，撞到 1003500011（顺序号不对）才往后加，
   * 撞到 1003500008（限流）就等 1.2s 重试同一事件。
   */
  private async tryStart(): Promise<boolean> {
    const candidates: string[] = ['PROGRESS', 'TIMER', 'WORKOUT'];
    let seq: number = 1;
    for (let i = 0; i < candidates.length; i++) {
      const candidate: string = candidates[i];
      for (let attempt = 0; attempt < 3; attempt++) {
        try {
          const view: liveViewManager.LiveView = await this.buildLiveViewWithEvent(candidate, seq);
          const result: liveViewManager.LiveViewResult = await liveViewManager.startLiveView(view);
          hilog.info(DOMAIN, TAG, 'startLiveView(%{public}s) seq=%{public}d result=%{public}d %{public}s',
            candidate, seq, result.resultCode, result.message);
          if (result.resultCode === 0) {
            this.started = true;
            this.eventName = candidate;
            this.sequence = seq;
            this.lastUpdateAt = Date.now();
            this.retryDelayMs = 20000;
            // 新卡刚建出来：清掉签名，第一帧内容一定要真的发出去
            this.contentSig = '';
            hilog.info(DOMAIN, TAG, 'live view started (%{public}s)', candidate);
            return true;
          }
          if (result.resultCode === 1003500006) {
            // 2.9 的结论：这多半是上一轮进程留下的残卡，不是「系统托管」。
            // 先按 sequence 清一遍再重试，清不掉就干脆接管它 —— 直接 update 成当前这首歌。
            if (!this.staleCleared) {
              this.staleCleared = true;
              await this.clearResidualForStart();
              seq = 1;
              continue;
            }
            if (await this.adoptResidual()) {
              return true;
            }
            this.markSystemOwned();
            return false;
          }
          if (result.resultCode === 1003500008) {
            await this.sleep(1200);
            continue;
          }
          if (result.resultCode === 1003500011) {
            seq += 1;
            continue;
          }
          break;
        } catch (error) {
          const err: BusinessError = error as BusinessError;
          hilog.warn(DOMAIN, TAG, 'startLiveView(%{public}s) seq=%{public}d failed code=%{public}d %{public}s',
            candidate, seq, err.code, err.message);
          if (err.code === 1003500006) {
            if (!this.staleCleared) {
              this.staleCleared = true;
              await this.clearResidualForStart();
              seq = 1;
              continue;
            }
            if (await this.adoptResidual()) {
              return true;
            }
            this.markSystemOwned();
            return false;
          }
          if (err.code === 1003500008) {
            await this.sleep(1200);
            continue;
          }
          if (err.code === 1003500011) {
            seq += 1;
            continue;
          }
          break;
        }
      }
    }
    return false;
  }

  /**
   * 清掉上一轮进程留下的同 id 实况窗。
   * stopLiveView 要带对 sequence，残卡的序号未知，所以从小往大试几个；
   * 每次之间留 180ms，别把每秒次数限流（1003500008）打满。
   */
  private async clearResidualForStart(): Promise<void> {
    const cur: number = await this.probeActiveSequence();
    if (cur <= 0) {
      return;
    }
    try {
      const code: number = await this.staleStopProbe(cur + 1);
      hilog.info(DOMAIN, TAG, 'residual stop cur=%{public}d result=%{public}d', cur, code);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'residual stop cur=%{public}d code=%{public}d', cur, err.code);
    }
  }

  /**
   * 接管残卡：清不掉的那张卡其实还是我们自己的，直接 update 成当前这首歌，
   * 让它从「上一首的旧卡」变成「现在这首歌的卡」，用户就不会看到串台的胶囊。
   * sequence 未知，同样 1..8 挨个试，撞到 1003500011（序号不对）就往后加。
   */
  private async adoptResidual(): Promise<boolean> {
    const cur: number = await this.probeActiveSequence();
    if (cur <= 0) {
      return false;
    }
    try {
      const view: liveViewManager.LiveView = await this.buildLiveViewWithEvent('PROGRESS', cur + 1);
      const result: liveViewManager.LiveViewResult = await liveViewManager.updateLiveView(view);
      hilog.info(DOMAIN, TAG, 'adopt residual cur=%{public}d result=%{public}d', cur, result.resultCode);
      if (result.resultCode === 0) {
        this.started = true;
        this.eventName = 'PROGRESS';
        this.sequence = cur + 1;
        this.lastUpdateAt = Date.now();
        this.retryDelayMs = 20000;
        return true;
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.info(DOMAIN, TAG, 'adopt residual code=%{public}d', err.code);
    }
    return false;
  }

  /** 系统已经给这个播放会话挂了实况窗：自建会被拒，停手并只在日志里说一次 */
  private markSystemOwned(): void {    if (this.systemOwned) {
      return;
    }
    this.systemOwned = true;
    hilog.info(DOMAIN, TAG,
      'live view is owned by system (AVSession media live view), stop self-hosting');
  }

  private async sleep(ms: number): Promise<void> {
    await new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  /**
   *   /** 停止播放 / 退出 App 时收掉实况窗 */
  async stop(): Promise<void> {
    this.cancelPauseHold();
    if (this.updateTimer !== -1) {
      clearTimeout(this.updateTimer);
      this.updateTimer = -1;
      this.updatePending = false;
    }
    if (!this.started) {
      return;
    }
    this.sequence += 1;
    let ok: boolean = false;
    try {
      const view: liveViewManager.LiveView = await this.buildLiveView(this.sequence);
      const result: liveViewManager.LiveViewResult = await liveViewManager.stopLiveView(view);
      hilog.info(DOMAIN, TAG, 'stopLiveView result=%{public}d', result.resultCode);
      ok = result.resultCode === 0;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'stopLiveView failed code=%{public}d %{public}s', err.code, err.message);
    }
    // 版本号对不上（进程被杀过、卡被划掉又重新挂上）时，读一次当前版本号再加一重试，
    // 宁可多试一次也别把卡留在状态栏上
    if (!ok) {
      const cur: number = await this.probeActiveSequence();
      if (cur > 0) {
        try {
          const code: number = await this.staleStopProbe(cur + 1);
          hilog.info(DOMAIN, TAG, 'stopLiveView recovered cur=%{public}d result=%{public}d', cur, code);
        } catch (error) {
          const err: BusinessError = error as BusinessError;
          hilog.info(DOMAIN, TAG, 'stop probe code=%{public}d', err.code);
        }
      }
    }
    this.started = false;
    this.sequence = 0;
    this.eventName = '';
    this.failStreak = 0;
    this.retryDelayMs = 20000;
    this.contentSig = '';
    this.agentClick = undefined;
    this.agentPrev = undefined;
    this.agentPlay = undefined;
    this.agentNext = undefined;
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
    const shown: string = this.lyric.length > 0 ? this.lyric : this.artist;
    const content: Array<liveViewManager.RichText> = [{ text: this.clip(shown, 30) }];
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
      // 胶囊图标必填：字符串形式只认 rawfile 里的文件名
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
      if (this.agentClick === undefined) {
        this.agentClick = await this.buildStartAgent();
      }
      primary.clickAction = this.agentClick as WantAgent;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'clickAction agent failed: %{public}s', err.message);
    }
    try {
      const playName: string = this.playing ? '暂停' : '播放';
      if (this.agentPrev === undefined || this.agentPlay === undefined || this.agentNext === undefined) {
        this.agentPrev = await this.buildCommonEventAgent(ACTION_PREV, 3001);
        this.agentPlay = await this.buildCommonEventAgent(ACTION_PLAY_PAUSE, 3002);
        this.agentNext = await this.buildCommonEventAgent(ACTION_NEXT, 3003);
      }
      const buttons: Array<liveViewManager.ServiceButton> = [
        { name: '上一首', clickAction: this.agentPrev as WantAgent },
        { name: playName, clickAction: this.agentPlay as WantAgent },
        { name: '下一首', clickAction: this.agentNext as WantAgent }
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
