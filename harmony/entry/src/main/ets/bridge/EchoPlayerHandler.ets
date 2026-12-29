import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeEmitter } from './BridgeTypes';
import { LockScreenSession, lockSession, TrackMetadataPayload, LyricDocLine } from './LockScreenSession';
import { LiveActivity } from './LiveActivity';
import { LyricCard } from './LyricCard';
import { LyricLineRec, LyricTimeline } from './LyricTimeline';
import { CardSnapshot, formBridge } from './FormBridge';
import { AudioFx, FxApplyResult, LocalEffectItem } from '../audio/AudioFx';

const DOMAIN: number = 0x0000;
const TAG: string = 'EchoPlayer';

interface DiagnosticsLiveInfo {
  isPlaying: boolean;
  isScreenOn: boolean;
  isAppInForeground: boolean;
  hasNativeSession: boolean;
  catalogSize: number;
  queuedCount: number;
}

interface DiagnosticsReport {
  events: string[];
  processExits: string[];
  formattedText: string;
  live: DiagnosticsLiveInfo;
}

/**
 * EchoPlayer 插件的鸿蒙实现。
 *
 * 关键：AVPlayer 的状态机是
 *   idle --(赋值 url)--> initialized --(prepare())--> prepared --(play())--> playing
 * 只赋值 url 不调用 prepare() 会永远停在 initialized，既不出声也不会有 timeUpdate 事件，
 * 前端看起来就是"点了播放没反应、进度条不走"。这里必须显式 prepare。
 *
 * 已接通：load / crossfadeToTrack / play / pause / stop / seek / setVolume / setSpeed / getState，
 * 事件：stateChange（含 isPlaying / isBuffering / ended）、timeUpdate、playerError。
 *
 * 尚未接通（原版依赖 ExoPlayer + Media3 的增强能力，返回空对象，前端不会崩但不生效）：
 *   - 音频变体选择 selectVariantAudioTrack
 *   - DSP 链路 setEqPreset / setEqBands / setSpatialEffectWetMix / setVocalRemovalConfig
 *   - 无缝队列预取 prepareNext / syncUpcomingTracks / syncFullQueueCatalog
 *   - 睡眠定时 setSleepTimer、逐字歌词 setLiveLyric、跨曲淡入淡出
 *
 * 另注：AVPlayer 单独使用没有后台播放能力，锁屏续播需要 AVSession + ContinuousTask。
 */
export class EchoPlayerHandler {
  private player: media.AVPlayer | null = null;
  private emitter: BridgeEmitter | null = null;
  private trackSeq: number = 0;
  private durationMs: number = 0;
  /** 原始文件的真实时长：头段渲染要按它把成品文件撑到整首长度，否则会「歌变短」 */
  private srcDurationMs: number = 0;
  private currentTimeMs: number = 0;
  private playing: boolean = false;
  private buffering: boolean = false;
  private pendingAutoPlay: boolean = false;
  /**
   * 「音频焦点」相关。
   * 用户真实意图：play() 置 true，pause()/stop() 置 false。被电话/微信语音/别的播放器打断时
   * 系统会替我们暂停，但**不改**这个意图位——打断一结束就能自己接着播。
   */
  private userIntentPlay: boolean = false;
  /** 这次暂停是不是被外部音频打断导致的（只有它才允许自动续播） */
  private interruptedWhilePlaying: boolean = false;
  /** 是否正处在「被压低音量」的 DUCK 状态 */
  private ducked: boolean = false;
  private localFd: number = -1;
  private volume: number = 1;
  private speed: number = 1;
  /** 锁屏/播控中心控件（全进程共用一份，设置页也要读它的长时任务状态） */
  private lock: LockScreenSession = lockSession;
  /** 实况窗 */
  private live: LiveActivity = new LiveActivity();
  private lyricSyncEnabled: boolean = true;
  /**
   * 「车载蓝牙歌词（AVRCP）」开关。
   * AVRCP 协议只带 title / artist / album，没有歌词位，所以原版（Android）的做法是：
   * 播放中把 AVMetadata.title 换成当前歌词行、artist 换成「歌名 - 艺人」，
   * 车机把它当标题滚出来。这里照搬同一套策略（见 LockScreenSession.pushMetadata）。
   */
  private btCarLyrics: boolean = false;
  /** 桌面卡片要显示的那几行字 */
  private cardTitle: string = '';
  private cardArtist: string = '';
  private cardCover: string = '';
  private cardLyric: string = '';
  /**
   * 卡片快照的曲目序号（= 当前 trackSeq）。
   * 卡片通道靠它判断「这条快照是不是上一首的旧数据」：切歌那一瞬间上一首的
   * prepared / timeUpdate 回调还会继续跑几帧，如果没有序号，它们会把上一首的歌名
   * 又推给卡片，卡片就跳回前一首了。
   */
  private cardSeq: number = 0;
  /**
   * 当前曲目是否已在 Web 的「我喜欢」里。
   *
   * Web 侧本来就在每次装曲、以及收藏状态变化时调 setFavoriteState({favorite})，
   * 只是原生以前没实现这个方法（白扔掉）。这里把它存下来一起推给桌面卡片，
   * 卡片上的爱心才能和 App 内「我喜欢」同步（实心红心 = 已收藏）。
   */
  private cardFavorite: boolean = false;
  /**
   * 原生歌词时间轴：Web 在歌词加载完成后整条交下来一次，
   * 之后逐行推进由 timeUpdate（原生 100ms 回调）驱动，后台/息屏也不会停。
   */
  private timeline: LyricTimeline = new LyricTimeline();
  private lastTimelineLine: string = '';
  private timelineLinePushes: number = 0;
  /** 临时排查：本地播放链路落盘日志 */
  private ctx: common.UIAbilityContext | null = null;

  // ------------------------- 音频后处理（10 段均衡 / 空间音效） -------------------------
  /** 解码 + 均衡 + 卷积的内核（native），只在用户真的调了效果时启用 */
  private fx: AudioFx = new AudioFx();
  /** 当前曲目的原始地址（可能是网络串） */
  private srcRaw: string = '';
  /** 当前曲目可被 native 直接读取的本地路径 */
  private srcLocalPath: string = '';
  /** 当前正在播的「处理成品」WAV 路径，空表示走原文件 */
  private bakedPath: string = '';
  /** 当前成品对应的参数签名，参数没变就不重复处理 */
  private bakedSig: string = '';
  /** 切歌自动接管时算好的成品：正在出声就不当场换源，等用户拖动 / 暂停时再换，
   *  这样「换源的一下停顿」永远落在本来就断一下的操作上，听感上无水花 */
  private pendingSwapPath: string = '';
  private pendingSwapSig: string = '';
  /** 待换源的那份成品覆盖到第几毫秒：超出这段就是还没补上的空白，不能换 */
  private pendingCoverToMs: number = 0;
  /** 已经提示过「已生效」的那套参数：同一套参数不再重复提示 */
  private notifiedSig: string = '';
  /** 正在后台处理 */
  private baking: boolean = false;
  /** 处理期间又有新参数进来，结束后再来一轮 */
  private bakeAgain: boolean = false;
  /** 换曲代次：旧曲的处理结果不能落到新曲上 */
  private fxToken: number = 0;
  /** 换源瞬间屏蔽状态回落，避免前端被 reset 打断成「暂停」 */
  private fxSwapping: boolean = false;
  /** 最近一次后处理错误，便于排查 */
  private fxLastError: string = '';
  /** 这一次处理是用户显式调了效果，处理完要回一条状态给界面 */
  private fxNotify: boolean = false;
  /** 排队中的这一轮是自动接管（静默） */
  private fxSilentQueued: boolean = false;
  private fxTimer: number = -1;
  /** 本次会话里用户用过音频效果：换曲后才值得花 CPU 预热解码缓存 */
  private fxUsed: boolean = false;
  /** 预热过的曲目代次，避免同一首反复预热 */
  private warmSeq: number = -1;
  /** 后台补齐的轮次：新的一轮开始就把上一轮的写盘结果作废 */
  private fillSeq: number = 0;
  /** 正在播的这份成品已经覆盖到第几毫秒（头段末尾之后是静音，补齐才填上） */
  private fxCoverMs: number = 0;
  /** 最近一次检查「补齐是否跑完」的时间，别每秒都去 stat 磁盘 */
  private fxFillCheckAt: number = 0;
  /** 正在等 native 补齐的那份成品：补完要能自动接回来 */
  private fxFillTarget: string = '';
  private fxFillSig: string = '';

  /**
   * 卡片命令回执：把「某个播放动作已经在 native 执行了」写进 filesDir/melune_card_ack。
   * 卡片扩展进程读这个时间戳判断这次点击有没有真正落地（内容 = 毫秒时间戳 + 方法名）。
   */
  private ackCard(method: string): void {
    const c = this.ctx;
    if (c === null) {
      return;
    }
    try {
      const path: string = `${c.filesDir}/melune_card_ack`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, `${Date.now()} ${method}`);
      fs.closeSync(file);
    } catch (error) {
      // 回执失败不影响播放
    }
  }

  private trace(line: string): void {
    const c = this.ctx;
    if (c === null) {
      return;
    }
    try {
      const file = fs.openSync(`${c.filesDir}/player_diag.txt`,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(file.fd, `${line}\n`);
      fs.closeSync(file);
    } catch (error) {
      // 诊断失败不影响播放
    }
  }

  setEmitter(emitter: BridgeEmitter): void {
    this.emitter = emitter;
  }

  /** 桥接初始化时调用：把 AbilityContext 交给锁屏会话与实况窗（AVSession / 长时任务都要它） */
  attach(context: common.UIAbilityContext, emitter: BridgeEmitter): void {
    this.emitter = emitter;
    this.ctx = context;
    this.fx.init(context);
    this.lock.attach(context, emitter);
    this.live.attach(context, emitter);
    // 通知栏常驻歌词已下线：清掉旧版本可能留在通知栏的那条
    void LyricCard.clearStale();
    formBridge.attach(context);
  }

  /** 把当前播放态推给桌面卡片（1*2 / 2*2 / 2*4 / 4*4 共用一份数据） */
  private pushCard(immediate: boolean): void {
    const snapshot: CardSnapshot = {
      title: this.cardTitle,
      artist: this.cardArtist,
      lyric: this.cardLyric,
      cover: this.cardCover,
      playing: this.playing,
      positionMs: this.currentTimeMs,
      durationMs: this.durationMs,
      seq: this.cardSeq,
      favorite: this.cardFavorite
    };
    if (immediate) {
      formBridge.pushNow(snapshot);
    } else {
      formBridge.push(snapshot);
    }
  }

  async handle(method: string, options: Record<string, Object>): Promise<string> {
    // 卡片命令回执：桌面卡片点播控后，卡片进程要能确认「这次命令到底有没有被执行」。
    // 只有真正走到 native 的播放动作才算数（App 被冻结/Web 没挂上监听时不会有这条回执，
    // 卡片那边就会升级成「带参拉起 App」，见 MeluneCardAbility.onFormEvent）。
    if (method === 'play' || method === 'pause' || method === 'fadeOutAndPause' || method === 'stop'
      || method === 'load' || method === 'crossfadeToTrack') {
      this.ackCard(method);
    }
    if (method === 'load' || method === 'crossfadeToTrack') {
      return await this.load(options);
    }
    if (method === 'play') {
      return await this.play();
    }
    if (method === 'pause' || method === 'fadeOutAndPause') {
      return await this.pause();
    }
    if (method === 'stop') {
      return await this.stop();
    }
    if (method === 'seek') {
      return await this.seek(options);
    }
    if (method === 'setVolume') {
      return await this.setVolume(options);
    }
    if (method === 'setSpeed') {
      return await this.setSpeed(options);
    }
    if (method === 'getState') {
      return this.getState();
    }
    if (method === 'setLiveLyric') {
      return await this.setLiveLyric(options);
    }
    if (method === 'setDesktopLyricsTimeline' || method === 'setLyricTimeline') {
      return this.setLyricTimeline(options);
    }
    if (method === 'setFavoriteState') {
      return this.setFavoriteState(options);
    }
    if (method === 'updateMetadata') {
      return await this.updateMetadata(options);
    }
    if (method === 'setNativeLiveLyricSyncEnabled') {
      return this.setLyricSyncEnabled(options);
    }
    if (method === 'setBluetoothCarLyrics') {
      return this.setBluetoothCarLyrics(options);
    }
    if (method === 'getPlaybackDiagnostics') {
      return this.getDiagnostics();
    }
    if (method === 'getAudioSpec') {
      return 'null';
    }
    if (method === 'getSleepTimerState') {
      return JSON.stringify({ mode: 'none', remainingMs: 0 });
    }
    if (method === 'listLocalSpatialEffects') {
      // 老版本只把下载的音效留在缓存里，这里补进「已下载」库
      this.fx.adoptActive();
      const items: LocalEffectItem[] = this.fx.listLocal();
      return JSON.stringify({ items: items });
    }
    if (method === 'setEqBands') {
      const raw = options['bands'];
      const bands: number[] = [];
      if (raw !== undefined && raw !== null) {
        const arr = raw as Object[];
        for (let i = 0; i < arr.length; i++) {
          bands.push(this.asNumber(arr[i], 0));
        }
      }
      this.fx.setBands(bands);
      this.fxNotify = true;
      this.fxUsed = true;
      this.scheduleFx(120);
      return JSON.stringify({ ok: this.fxLastError.length === 0, error: this.fxLastError, bands: this.fx.bands() });
    }
    if (method === 'setEqPreset') {
      const preset = this.asText(options['preset']);
      this.fx.applyPreset(preset);
      this.fxNotify = true;
      this.fxUsed = true;
      this.scheduleFx(150);
      return JSON.stringify({
        ok: this.fxLastError.length === 0,
        error: this.fxLastError,
        preset: preset,
        bands: this.fx.bands()
      });
    }
    if (method === 'applySpatialEffect') {
      return await this.applySpatialEffect(options);
    }
    if (method === 'setSpatialEffectWetMix') {
      const wet = options['wetMix'] === undefined ? 1 : Number(options['wetMix']);
      this.fx.setWet(wet);
      this.fxUsed = true;
      this.scheduleFx(180);
      return JSON.stringify({ ok: true, wetMix: this.fx.wetMix() });
    }
    if (method === 'clearSpatialEffect') {
      this.fx.clearSpatial();
      this.scheduleFx(120);
      return JSON.stringify({ ok: true });
    }
    if (method === 'deleteLocalSpatialEffect') {
      const id = this.asText(options['id']);
      const removed = this.fx.deleteLocal(id);
      return JSON.stringify({ ok: removed });
    }
    if (method === 'importLocalSpatialEffect') {
      return await this.importLocalEffect();
    }
    // 其余增强能力：静默返回，避免前端 await 挂死
    return '{}';
  }

  // ------------------------------------------------------------------ 后处理编排

  /** 参数变了之后排队一次后处理，避免滑杆拖动时反复解码整首歌 */
  private scheduleFx(delayMs: number, silent: boolean = false): void {
    if (this.fxTimer >= 0) {
      clearTimeout(this.fxTimer);
    }
    this.fxSilentQueued = silent;
    this.fxTimer = setTimeout(() => {
      this.fxTimer = -1;
      const quiet: boolean = this.fxSilentQueued;
      this.fxSilentQueued = false;
      void this.refreshFx(true, quiet);
    }, delayMs);
  }

  /**
   * 换曲后空闲时预热解码缓存：用户再用均衡 / 空间音效时只剩处理时间，
   * 不必每次都为整首歌等一次解码。只预热本地文件，网络曲目不提前下载。
   * 效果本来就开着时不预热：头段 / 补齐那条链路自己会解出完整缓存，重复解码只是白烧 CPU。
   */
  private scheduleWarm(): void {
    if (!this.fxUsed || this.srcLocalPath.length === 0) {
      return;
    }
    if (this.fx.isActive()) {
      return;
    }
    if (this.warmSeq === this.trackSeq) {
      return;
    }
    this.warmSeq = this.trackSeq;
    const local = this.srcLocalPath;
    const token = this.fxToken;
    setTimeout(() => {
      if (token !== this.fxToken || !this.fxUsed || this.fx.isActive()) {
        return;
      }
      void this.fx.warm(local);
    }, 1200);
  }

  /** 后处理成功了就**不再往界面上抛任何状态**：
   *  效果有没有开，设置页的选中态本来就看得见；顶栏每切一首弹一次
   *  「空间音效已生效」是用户反复投诉的点，这里彻底安静。
   *  只有失败才回一条，避免用户以为生效了其实是没生效。 */
  private reportFxApplied(): void {
    this.fxNotify = false;
    this.notifiedSig = this.fx.signature();
  }

  private reportFxFailed(message: string): void {
    if (!this.fxNotify) {
      return;
    }
    this.fxNotify = false;
    const text = message.length > 0 ? message : '未知原因';
    this.emit('playerError', JSON.stringify({
      code: 'fxStatus',
      message: `音频效果处理失败：${text}`,
      trackSeq: this.trackSeq
    }));
  }

  /** 把当前曲目按最新参数处理成 WAV 并换源；参数归零则换回原文件。
   *  silent = 这一轮是「切歌自动接管」，不出提示（用户只改了设置才需要提示） */
  private async refreshFx(allowRetry: boolean, silent: boolean = false): Promise<void> {
    if (this.srcLocalPath.length === 0 && this.srcRaw.length === 0) {
      return;
    }
    if (this.baking) {
      this.bakeAgain = true;
      return;
    }
    if (!this.fx.isActive()) {
      this.notifiedSig = '';
      this.dropPendingSwap();
      if (this.fxFillTarget.length > 0) {
        const staleFill = this.fxFillTarget;
        this.fxFillTarget = '';
        this.fxFillSig = '';
        this.fx.removeQuiet(staleFill);
      }
      if (this.bakedPath.length > 0) {
        const previous = this.bakedPath;
        this.bakedPath = '';
        this.bakedSig = '';
        this.fxCoverMs = 0;
        await this.swapTo(this.srcLocalPath.length > 0 ? this.srcLocalPath : this.srcRaw, previous);
      }
      return;
    }
    const sig = this.fx.signature();
    if (sig === this.bakedSig && this.bakedPath.length > 0) {
      return;
    }
    if (sig === this.pendingSwapSig && this.pendingSwapPath.length > 0) {
      return;
    }
    const token = this.fxToken;
    this.baking = true;
    const dst = this.fx.cachePath(`fx_${token}_${Date.now()}.wav`);
    try {
      const src = this.srcLocalPath.length > 0
        ? this.srcLocalPath
        : await this.fx.ensureLocalFile(this.srcRaw);
      if (src !== this.srcLocalPath && src.length > 0) {
        this.srcLocalPath = src;
      }
      // 只先渲染「当前播放位置往后一段」：几秒内就能换源听到效果，
      // 剩下的整首交给 native 线程补齐，不再让用户为整首歌等一次处理。
      // 头段要留够补齐跑完的时间：三分钟的歌整首补齐实测要 20~40 秒，
      // 45 秒头段能把这段等待整个盖住，用户就听不到「效果断了一下」。
      const startedAt = Date.now();
      const res = await this.fx.renderHead(src, dst, this.currentTimeMs, 45000, this.srcDurationMs);
      if (token !== this.fxToken) {
        this.fx.removeQuiet(dst);
        return;
      }
      if (!res.ok) {
        this.fxLastError = res.error;
        this.trace(`fx head failed: ${res.error}`);
        this.fx.removeQuiet(dst);
        if (!silent) {
          this.reportFxFailed(res.error);
        }
      } else {
        const previous = this.bakedPath;
        // 头段只覆盖了一部分（后面等 native 补齐）还是整首都渲染好了
        const partial: boolean = res.fromFrame > 0 || res.toFrame < res.totalFrames;
        const coverMs: number = res.sampleRate > 0 ? (res.toFrame / res.sampleRate) * 1000 : 0;
        this.trace(`fx head ok ${Date.now() - startedAt}ms ${dst} frames=[${res.fromFrame},${res.toFrame})/${res.totalFrames}`);
        // 切歌自动接管（silent）时正放着原声：**不在这里换源**。
        // 换源要 reset→prepare，一换就是一耳朵的停顿，用户点名投诉。
        // 先把成品存成「待换源」，等用户拖动进度条 / 暂停（本来就断一下）时再换上去。
        if (silent && this.playing && !this.fxSwapping) {
          this.dropPendingSwap();
          this.pendingSwapPath = dst;
          this.pendingSwapSig = sig;
          this.pendingCoverToMs = coverMs;
          this.fxCoverMs = 0;
          // 记下这份等补齐的成品：补齐跑完后要能自动接回来
          this.fxFillTarget = partial ? dst : '';
          this.fxFillSig = partial ? sig : '';
          this.fxLastError = '';
          this.trace(`fx head deferred to seek/pause ${dst} cover=${Math.round(this.pendingCoverToMs)}ms`);
          // native 已经自己排队补齐整首（autoFill），前端再调一次会两个线程同写一个文件
          if (!partial) {
            return;
          }
          if (res.autoFill !== true) {
            void this.fillRest(token, src, dst, sig, 300);
          }
          return;
        }
        const swapped = await this.swapTo(dst, previous);
        if (swapped) {
          this.bakedPath = dst;
          this.bakedSig = sig;
          this.fxCoverMs = coverMs;
          this.fxFillTarget = partial ? dst : '';
          this.fxFillSig = partial ? sig : '';
          this.fxLastError = '';
          if (!silent) {
            this.reportFxApplied();
          }
          // 换源成功后再补齐整首（写的就是正在播的这份成品，不必二次换源）；
          // 已经是整首渲染（拿不到时长时走的兜底）就不用再补一遍
          if (partial && res.autoFill !== true) {
            void this.fillRest(token, src, dst, sig, 300);
          }
        } else {
          // 换源失败要把播放器拉回原文件，否则会停在静音/暂停状态
          this.bakedPath = '';
          this.bakedSig = '';
          this.fxCoverMs = 0;
          this.fxLastError = '处理结果无法播放（换源失败）';
          this.trace('fx swap rejected, recover to source');
          await this.swapTo(this.srcLocalPath.length > 0 ? this.srcLocalPath : this.srcRaw, '');
          this.fx.removeQuiet(dst);
          if (!silent) {
            this.reportFxFailed(this.fxLastError);
          }
        }
      }
    } catch (error) {
      const err = error as BusinessError;
      this.fxLastError = err.message;
      this.trace(`fx failed code=${err.code} msg=${err.message}`);
      this.fx.removeQuiet(dst);
      if (!silent) {
        this.reportFxFailed(err.message);
      }
    } finally {
      this.baking = false;
      if (this.bakeAgain) {
        this.bakeAgain = false;
        if (allowRetry) {
          void this.refreshFx(true);
        }
      }
    }
  }

  /**
   * 后台补齐：把整首按同一套参数写进正在播的那份成品（不换源）。
   * 期间用户又改了参数 / 换了歌就直接作废，别把过期结果写进去。
   */
  private async fillRest(token: number, src: string, dst: string, sig: string, delayMs: number): Promise<void> {
    const seq = this.fillSeq + 1;
    this.fillSeq = seq;
    if (delayMs > 0) {
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, delayMs);
      });
    }
    if (seq !== this.fillSeq || token !== this.fxToken || !this.fxFileLive(dst, sig)) {
      return;
    }
    // 用户正在调参数（头段渲染中）就让路，别跟他这一下抢 CPU 和解码
    let waits = 0;
    while (this.fx.busy() && waits < 40) {
      waits++;
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, 100);
      });
      if (seq !== this.fillSeq || token !== this.fxToken || !this.fxFileLive(dst, sig)) {
        return;
      }
    }
    const startedAt = Date.now();
    const res = await this.fx.renderRest(src, dst);
    if (seq !== this.fillSeq || token !== this.fxToken || !this.fxFileLive(dst, sig)) {
      this.trace(`fx rest stale ok=${res.ok}`);
      return;
    }
    if (res.ok) {
      this.fx.markFilled(dst);
      this.trace(`fx rest ok ${Date.now() - startedAt}ms total=${res.totalFrames}`);
    } else if (res.cancelled === true) {
      // 被用户新的一次调节打断，正常现象：下一轮会重新补齐
      this.trace(`fx rest aborted ${Date.now() - startedAt}ms`);
    } else {
      this.trace(`fx rest failed: ${res.error}`);
    }
  }


  /** 这份成品现在还「算数」吗：要么正在播，要么是等着换上去的那份 */
  private fxFileLive(dst: string, sig: string): boolean {
    if (this.bakedPath === dst && this.bakedSig === sig) {
      return true;
    }
    return this.pendingSwapPath === dst && this.pendingSwapSig === sig;
  }

  /** 丢掉待换源的那份成品（换曲、关效果、参数又改了都用得上） */
  private dropPendingSwap(): void {
    this.pendingCoverToMs = 0;
    if (this.pendingSwapPath.length === 0) {
      this.pendingSwapSig = '';
      return;
    }
    const stale = this.pendingSwapPath;
    this.pendingSwapPath = '';
    this.pendingSwapSig = '';
    if (this.fxFillTarget === stale) {
      this.fxFillTarget = '';
      this.fxFillSig = '';
    }
    if (stale !== this.bakedPath) {
      this.fx.removeQuiet(stale);
    }
  }

  /**
   * 把「待换源」的那份成品换上去。只在该换的时候调用：
   * 用户拖动进度条（本来就要断一下）、暂停、或者开播前。
   * targetMs：换上去之后要从哪一毫秒接着放；超出成品已渲染的范围就不换
   * （那一段还是空白，换了会没声音），交给调用方重新处理。
   */
  private async flushPendingSwap(targetMs: number = -1): Promise<boolean> {
    if (this.pendingSwapPath.length === 0) {
      return false;
    }
    const at: number = targetMs >= 0 ? targetMs : this.currentTimeMs;
    // 成品只渲染到 pendingCoverToMs，超出 1 秒的余量就不换，避免「拖到后半段变哑」
    if (this.pendingCoverToMs > 0 && at > this.pendingCoverToMs - 1000) {
      this.trace(`fx pending skip at=${Math.round(at)} cover=${Math.round(this.pendingCoverToMs)}`);
      this.dropPendingSwap();
      return false;
    }
    const pending = this.pendingSwapPath;
    const sig = this.pendingSwapSig;
    const previous = this.bakedPath;
    this.fxSwapping = true;
    const ok = await this.swapTo(pending, previous);
    this.fxSwapping = false;
    if (ok) {
      this.pendingSwapPath = '';
      this.pendingSwapSig = '';
      this.bakedPath = pending;
      this.bakedSig = sig;
      this.fxCoverMs = this.pendingCoverToMs;
      this.pendingCoverToMs = 0;
      this.fxLastError = '';
      this.trace(`fx pending swapped ${pending}`);
      return true;
    }
    this.pendingSwapPath = '';
    this.pendingSwapSig = '';
    this.pendingCoverToMs = 0;
    this.trace('fx pending swap failed, recover source');
    // 换源中途失败时播放器可能已经被 reset 成 idle：必须把它拉回能出声的那份，
    // 否则就是「歌突然不出声」
    const fallback = previous.length > 0 ? previous : (this.srcLocalPath.length > 0 ? this.srcLocalPath : this.srcRaw);
    if (fallback.length > 0) {
      const restored = await this.swapTo(fallback, '');
      if (restored && previous.length > 0) {
        this.bakedPath = previous;
        this.bakedSig = '';
      }
    }
    return false;
  }

  /**
   * 交叉淡化换源：新开一台 AVPlayer 播同一份成品，静音预热到当前进度，
   * 确认真的在出声后，200ms 内把旧播放器音量收到 0、新播放器拉到目标音量，
   * 再把主指针交给新的播放器并释放旧的。
   * 这样换源不再有「音频通道断开」的空隙（reset 方案必然断一次），
   * 播控 / 车机 / 卡片也不会看到一次「停了→又播」，避免车机顺势切歌。
   */
  private async swapByCrossfade(path: string, positionMs: number): Promise<boolean> {
    const oldPlayer: media.AVPlayer | null = this.player;
    if (oldPlayer === null || path.length === 0) {
      return false;
    }
    this.fxSwapping = true;
    let next: media.AVPlayer | null = null;
    let nextFd: number = -1;
    try {
      next = await media.createAVPlayer();
      try {
        next.audioRendererInfo = {
          usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
          rendererFlags: 0
        };
        next.audioInterruptMode = audio.InterruptMode.SHARE_MODE;
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'fade audio focus config failed: %{public}s', `${error}`);
      }
      this.attachPlayer(next);
      if (this.isLocalSource(path)) {
        const local = this.localPath(path);
        const file = fs.openSync(local, fs.OpenMode.READ_ONLY);
        nextFd = file.fd;
        const size = fs.statSync(local).size;
        next.fdSrc = { fd: nextFd, offset: 0, length: size };
      } else {
        next.url = path;
      }
      const inited = await this.waitForState(next, 'initialized', 4000);
      if (!inited) {
        throw new Error(`fade not initialized state=${next.state}`);
      }
      await next.prepare();
      if (positionMs > 150) {
        await next.seek(positionMs, media.SeekMode.SEEK_CLOSEST);
      }
      // 先静音播起来：等它真的在出声了再淡化，避免「新的还没声、旧的已经没了」
      try {
        next.setVolume(0);
      } catch (error) {
        // ignore
      }
      await next.play();
      const started = await this.waitForState(next, 'playing', 2500);
      if (!started) {
        throw new Error(`fade not playing state=${next.state}`);
      }
      const oldFd: number = this.localFd;
      this.player = next;
      this.localFd = nextFd;
      nextFd = -1;
      await this.crossfadeVolume(oldPlayer, next, 220);
      try {
        oldPlayer.pause();
      } catch (error) {
        // 旧的已经停了也算达到目的
      }
      try {
        await oldPlayer.reset();
      } catch (error) {
        // ignore
      }
      try {
        oldPlayer.release();
      } catch (error) {
        // ignore
      }
      if (oldFd >= 0) {
        try {
          fs.closeSync(oldFd);
        } catch (error) {
          // ignore
        }
      }
      return true;
    } catch (error) {
      const err = error as BusinessError;
      this.trace(`fx crossfade failed: ${err.message}`);
      if (next !== null) {
        try {
          next.release();
        } catch (error2) {
          // ignore
        }
      }
      if (nextFd >= 0) {
        try {
          fs.closeSync(nextFd);
        } catch (error2) {
          // ignore
        }
      }
      return false;
    } finally {
      this.fxSwapping = false;
    }
  }

  /** 两台播放器之间的音量交叉淡化：旧 1→0，新 0→目标音量 */
  private async crossfadeVolume(from: media.AVPlayer, to: media.AVPlayer, totalMs: number): Promise<void> {
    const steps: number = 8;
    const stepMs: number = Math.max(12, Math.round(totalMs / steps));
    const target: number = this.volume;
    for (let i = 1; i <= steps; i++) {
      const t: number = i / steps;
      try {
        from.setVolume(target * (1 - t));
      } catch (error) {
        // 旧播放器可能已释放，忽略
      }
      try {
        to.setVolume(target * t);
      } catch (error) {
        // ignore
      }
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, stepMs);
      });
    }
    try {
      to.setVolume(target);
    } catch (error) {
      // ignore
    }
  }

  /**
   * 把播放器换到另一个文件，保住当前进度与播放意图。
   * 换源期间屏蔽状态回落，否则 Web 会看到一次「暂停」。
   */
  private async swapTo(path: string, oldPath: string): Promise<boolean> {
    if (path.length === 0) {
      return false;
    }
    const player = await this.ensurePlayer();
    const positionMs = this.currentTimeMs;
    const shouldPlay = this.playing || this.userIntentPlay;

    // 正在出声时绝不 reset 换源：reset 会把音频通道整个断一次，那就是能听见的卡顿；
    // 播控/车机还会看到一次「停了→又播」，部分车机顺势切下一首。
    // 先试交叉淡化；不成再退回 reset（静音/暂停场景本来就没有空隙，直接用 reset 更省事）。
    if (shouldPlay && player.state === 'playing') {
      const faded = await this.swapByCrossfade(path, positionMs);
      if (faded) {
        this.emitState('playing');
        this.emitTime(this.currentTimeMs);
        if (oldPath.length > 0 && oldPath !== path) {
          this.fx.removeQuiet(oldPath);
        }
        return true;
      }
      this.trace('fx crossfade failed, fallback to reset swap');
    }

    this.fxSwapping = true;
    try {
      if (player.state !== 'idle') {
        await player.reset();
      }
      if (this.isLocalSource(path)) {
        const local = this.localPath(path);
        let fd = -1;
        let size = 0;
        try {
          const file = fs.openSync(local, fs.OpenMode.READ_ONLY);
          fd = file.fd;
          size = fs.statSync(local).size;
        } catch (error) {
          const err = error as BusinessError;
          this.trace(`fx swap open failed code=${err.code} path=${local}`);
          this.fxSwapping = false;
          return false;
        }
        this.closeLocalFd();
        this.localFd = fd;
        player.fdSrc = { fd: fd, offset: 0, length: size };
      } else {
        this.closeLocalFd();
        player.url = path;
      }
      const inited = await this.waitForState(player, 'initialized', 4000);
      if (!inited) {
        this.trace(`fx swap not initialized state=${player.state}`);
        return false;
      }
      await player.prepare();
      if (path === this.srcLocalPath && player.duration > 0) {
        this.srcDurationMs = player.duration;
      }
      if (positionMs > 150) {
        await player.seek(positionMs, media.SeekMode.SEEK_CLOSEST);
      }
      if (shouldPlay) {
        await player.play();
      }
      // 换源期间屏蔽了状态上报，这里补一次真实状态与进度，别让前端一直以为在暂停
      this.emitState(player.state);
      this.emitTime(this.currentTimeMs);
      // 旧成品已换了人用，删掉省空间
      if (oldPath.length > 0 && oldPath !== path) {
        this.fx.removeQuiet(oldPath);
      }
      return true;
    } catch (error) {
      const err = error as BusinessError;
      this.trace(`fx swap failed code=${err.code} msg=${err.message}`);
      return false;
    } finally {
      this.fxSwapping = false;
    }
  }

  private async applySpatialEffect(options: Record<string, Object>): Promise<string> {
    const name = this.asText(options['name']);
    const id = this.asText(options['id']);
    const source = this.asText(options['source']);
    const wet = options['wetMix'] === undefined ? 1 : Number(options['wetMix']);
    let rawUrl = this.asText(options['url']);
    if (rawUrl.length === 0) {
      const urls = options['urls'];
      if (urls !== undefined && urls !== null) {
        const arr = urls as Object[];
        for (let i = 0; i < arr.length; i++) {
          const candidate = this.asText(arr[i]);
          if (candidate.length > 0) {
            rawUrl = candidate;
            break;
          }
        }
      }
    }
    if (rawUrl.length === 0 && source === 'local') {
      rawUrl = id;
    }
    let irPath = '';
    try {
      irPath = await this.fx.resolveImpulse(rawUrl);
    } catch (error) {
      const err = error as BusinessError;
      const message = err.message !== undefined ? err.message : '音效文件加载失败';
      this.trace(`spatial resolve failed: ${message}`);
      return JSON.stringify({ ok: false, error: message });
    }
    this.fx.setWet(wet);
    // 下载来的音效同时存进「已下载」库，并把库里的路径当成 id 回给前端，
    // 这样设置页「已下载」里能看到它、并且显示成当前选中
    let effectId = id;
    if (source !== 'local') {
      const stored = this.fx.storeImpulse(irPath, name);
      if (stored !== irPath) {
        irPath = stored;
        effectId = stored;
      }
    }
    this.fx.setSpatial(effectId, name, source, irPath);
    this.fxUsed = true;
    // 这次要求「设置就生效」：等第一轮处理真的成功再回 ok，失败如实报错
    await this.refreshFx(false);
    if (this.baking && this.bakedPath.length === 0) {
      const deadline: number = Date.now() + 8000;
      while (this.baking && Date.now() < deadline) {
        await new Promise<void>((resolve: () => void) => {
          setTimeout(() => {
            resolve();
          }, 120);
        });
      }
      await this.refreshFx(false);
    }
    if (this.fxLastError.length > 0 && this.bakedPath.length === 0) {
      return JSON.stringify({ ok: false, error: this.fxLastError });
    }
    return JSON.stringify({ ok: true, id: effectId, name: name });
  }

  private async importLocalEffect(): Promise<string> {
    const context = this.ctx;
    if (context === null) {
      return JSON.stringify({ ok: false, cancelled: false, error: '应用上下文未就绪' });
    }
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.wav', '.mp3', '.m4a', '.flac', '.ogg', '.aac'];
      const documentPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        return JSON.stringify({ ok: false, cancelled: true });
      }
      const uri = uris[0];
      const rawName = uri.substring(uri.lastIndexOf('/') + 1);
      const name = decodeURIComponent(rawName);
      let path = uri;
      if (uri.startsWith('file://')) {
        path = new fileUri.FileUri(uri).path;
      }
      const saved = this.fx.copyIntoStore(path, name);
      const size = fs.statSync(saved).size;
      return JSON.stringify({
        ok: true,
        cancelled: false,
        id: saved,
        name: name.replace(/\.[^.]+$/, ''),
        sizeBytes: size
      });
    } catch (error) {
      const err = error as BusinessError;
      this.trace(`import local fx failed code=${err.code} msg=${err.message}`);
      return JSON.stringify({ ok: false, cancelled: true, error: err.message });
    }
  }

  private async ensurePlayer(): Promise<media.AVPlayer> {
    const cached = this.player;
    if (cached !== null) {
      return cached;
    }
    const player: media.AVPlayer = await media.createAVPlayer();
    hilog.info(DOMAIN, TAG, 'AVPlayer created');

    // 声明「我是音乐流」并加入共享焦点：这样来电/微信语音/别的播放器能正常接管，
    // 而通知铃声这类不抢焦点的声音会跟音乐共存，不会把我们顶停。
    try {
      player.audioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      };
      player.audioInterruptMode = audio.InterruptMode.SHARE_MODE;
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'audio focus config failed: %{public}s', `${error}`);
    }

    this.attachPlayer(player);
    this.player = player;
    return player;
  }

  /**
   * 给某个 AVPlayer 挂事件。主播放器换源时会短暂出现两台播放器（交叉淡化），
   * 所以每个回调都先确认「自己还是当前主播放器」，否则旧播放器的尾巴事件
   * 会把状态改回去（表现为进度跳、播放键乱跳、卡片误判）。
   */
  private attachPlayer(player: media.AVPlayer): void {
    // 音频焦点被打断必须自己处理：系统只会替我们暂停，恢复得由 App 主动拉起，
    // 否则就是「被通知/别的声音碰一下，音乐再也不响了」。
    player.on('audioInterrupt', (event: audio.InterruptEvent) => {
      hilog.info(DOMAIN, TAG, 'audioInterrupt hint=%{public}d force=%{public}d type=%{public}d',
        event.hintType, event.forceType, event.eventType);
      this.trace(`interrupt hint=${event.hintType} force=${event.forceType} type=${event.eventType}`);
      if (player !== this.player) {
        return;
      }
      this.onAudioInterrupt(player, event);
    });

    player.on('stateChange', (state: media.AVPlayerState, reason: media.StateChangeReason) => {
      hilog.info(DOMAIN, TAG, 'state -> %{public}s reason=%{public}d seq=%{public}d',
        state, reason, this.trackSeq);
      if (player !== this.player) {
        return;
      }
      this.playing = state === 'playing';
      this.buffering = state === 'initialized';
      if (state === 'initialized') {
        // initialized 才是 official 允许设置音频流属性的状态，这里再补一次（idle 时设可能被拒）
        try {
          player.audioRendererInfo = {
            usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
            rendererFlags: 0
          };
          player.audioInterruptMode = audio.InterruptMode.SHARE_MODE;
        } catch (error) {
          hilog.warn(DOMAIN, TAG, 'audio focus config on initialized failed: %{public}s', `${error}`);
        }
      }
      if (state === 'prepared') {
        this.durationMs = player.duration;
        // 换源期间（fxSwapping）的时长是成品文件的，别拿它当原始时长
        if (!this.fxSwapping && this.bakedPath.length === 0 && player.duration > 0) {
          this.srcDurationMs = player.duration;
        }
        // 换源时不能把进度清零：Web 的播放进度/歌词会先跳回 0:00 再被 seek 顶回来，
        // 那一瞬间就是用户看到的「跳屏」。
        if (!this.fxSwapping) {
          this.currentTimeMs = 0;
        }
        if (this.pendingAutoPlay) {
          this.pendingAutoPlay = false;
          player.play().catch((error: BusinessError) => {
            hilog.error(DOMAIN, TAG, 'auto play failed: %{public}s', error.message);
          });
        }
      }
      if (state === 'completed') {
        // 换源收尾时旧播放器可能报一次 completed，那是我们自己造成的，不能当真播完
        if (this.fxSwapping) {
          return;
        }
        this.playing = false;
        this.currentTimeMs = this.durationMs;
      }
      if (state === 'released') {
        this.player = null;
      }
      // 锁屏控件 / 实况窗跟随 AVPlayer 的真实状态
      // 换源会经历一次 idle→initialized→prepared，这段「没在播」不推给播控/车机，
      // 否则车载端每次音效生效都看到一次暂停→播放，听感上就是卡一下。
      if (!this.fxSwapping) {
        void this.lock.onPlaybackState(state === 'playing', this.currentTimeMs, this.durationMs);
        void this.live.onPlayState(state === 'playing');
        this.pushCard(true);
      }
      // 效果换源会经历一次 idle→initialized，别把这段时间的「没在播」推给前端
      if (!this.fxSwapping) {
        this.emitState(state);
      }
    });

    player.on('timeUpdate', (time: number) => {
      if (player !== this.player) {
        return;
      }
      this.currentTimeMs = time;
      // 换源瞬间 AVPlayer 会先报旧文件的 0 / 末尾时间，这时候别推给前端与播控，
      // 等 seek 完、真正出声后再按真实进度继续（否则进度条和歌词闪一下）。
      if (this.fxSwapping) {
        return;
      }
      void this.lock.onPosition(time);
      this.syncTimelineLyric(time);
      this.pushCard(false);
      this.emitTime(time);
    });

    player.on('durationUpdate', (duration: number) => {
      if (player !== this.player) {
        return;
      }
      if (duration > 0) {
        this.durationMs = duration;
      }
    });

    player.on('error', (error: BusinessError) => {
      if (player !== this.player) {
        return;
      }
      hilog.error(DOMAIN, TAG, 'player error code=%{public}d message=%{public}s',
        error.code, error.message);
      this.playing = false;
      this.buffering = false;
      this.emit('playerError', JSON.stringify({
        code: String(error.code),
        message: error.message,
        trackSeq: this.trackSeq
      }));
    });
  }

  /** 轮询等待 AVPlayer 进入指定状态：赋值 url 后的状态迁移是异步的 */
  private async waitForState(player: media.AVPlayer, target: string, timeoutMs: number): Promise<boolean> {
    const deadline: number = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      if (player.state === target) {
        return true;
      }
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, 30);
      });
    }
    return player.state === target;
  }

  private async load(options: Record<string, Object>): Promise<string> {
    let url: string = options['url'] as string;
    // 下行音频走的是 WebView 内部虚拟源（https://melune.local/__melune/media?p=<文件>），
    // 这个域名只有 ArkWeb 认，AVPlayer 解析不了 —— 换成真实沙箱路径当本地文件播。
    const mediaPath: string = this.mediaUrlToPath(url);
    if (mediaPath.length > 0) {
      url = `file://${mediaPath}`;
    }
    const trackSeq: number = options['trackSeq'] === undefined ? 0 : options['trackSeq'] as number;
    const startPositionMs: number = options['startPositionMs'] === undefined
      ? 0 : options['startPositionMs'] as number;
    const autoPlay: boolean = options['autoPlay'] === undefined ? true : options['autoPlay'] as boolean;

    hilog.info(DOMAIN, TAG, 'load seq=%{public}d auto=%{public}s start=%{public}d url=%{public}s',
      trackSeq, String(autoPlay), startPositionMs, url);

    this.trackSeq = trackSeq;
    // 卡片快照跟着曲目序号走：比它旧的快照会被 FormBridge 丢掉（防上一首的回调刷回旧歌）
    this.cardSeq = trackSeq;
    // 新歌歌词还没下来，先清掉上一首挂着的那一行，否则卡片上歌名换了歌词还是旧的
    this.cardLyric = '';
    this.durationMs = 0;
    // 换曲先清零，等原始文件 prepare 完再记真实时长（后面头段渲染要靠它撑满文件长度）
    this.srcDurationMs = 0;
    this.currentTimeMs = 0;
    this.playing = false;
    // 换曲代次 +1：上一首还在后台跑的后处理结果必须作废
    this.fxToken = this.fxToken + 1;
    this.bakedSig = '';
    this.bakeAgain = false;
    this.srcRaw = url;
    this.srcLocalPath = this.isLocalSource(url) ? this.localPath(url) : '';
    // 换曲：清掉上一首留下的头段 / 补齐临时缓存
    this.fx.beginTrack(this.srcLocalPath);
    this.warmSeq = -1;
    this.fillSeq = this.fillSeq + 1;
    // 换曲时用户意图跟随 autoPlay：自动连播算「想听」，交给打断逻辑正确处理
    this.userIntentPlay = autoPlay;
    this.interruptedWhilePlaying = false;
    // 换曲先清掉上一首的时间轴，新的歌词加载完 Web 会立刻把新的交下来
    this.timeline.clear();
    this.lastTimelineLine = '';

    const player: media.AVPlayer = await this.ensurePlayer();
    if (player.state !== 'idle') {
      await player.reset();
    }
    // 上一首的「处理成品」已经没人播了，顺手清掉
    if (this.bakedPath.length > 0) {
      const stale = this.bakedPath;
      this.bakedPath = '';
      this.fxCoverMs = 0;
      this.fxFillCheckAt = 0;
      this.fx.removeQuiet(stale);
    }
    // 等补齐的那份也属于上一首：新的一首会重新处理
    if (this.fxFillTarget.length > 0) {
      const staleFill = this.fxFillTarget;
      this.fxFillTarget = '';
      this.fxFillSig = '';
      this.fx.removeQuiet(staleFill);
    }
    // 历史成品（包括之前版本漏删的）一起清掉，别让缓存越积越大
    this.fx.pruneBaked('');
    // 上一首「待换源」的那份也作废：新的一首会重新按参数处理
    this.dropPendingSwap();
    this.pendingAutoPlay = autoPlay;
    // 本地音乐：文档选择器给的是 file://docs/... 这类 URI，AVPlayer 的 url 属性吃不掉，
    // 必须用 fd 打开后交给 fdSrc；网络串仍走 url。
    this.closeLocalFd();
    if (this.isLocalSource(url)) {
      const path: string = this.localPath(url);
      this.trace(`local load url=${url} path=${path}`);
      let fd: number = -1;
      try {
        const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
        fd = file.fd;
        this.trace(`open ok fd=${fd}`);
      } catch (error) {
        const err = error as BusinessError;
        this.trace(`open FAILED code=${err.code} msg=${err.message}`);
        // 13900001：这台机器的持久授权可能还没激活（例如刚冷启动、没跑过扫描）。
        // 用路径反推文档 URI，重新 persist + activate 后再试一次。
        if (err.code === 13900001 && await this.reviveGrant(path)) {
          try {
            const retryFile = fs.openSync(path, fs.OpenMode.READ_ONLY);
            fd = retryFile.fd;
            this.trace(`open RETRY ok fd=${fd}`);
          } catch (retryError) {
            const retryErr = retryError as BusinessError;
            this.trace(`open RETRY FAILED code=${retryErr.code}`);
            throw retryError as Error;
          }
        } else {
          throw error as Error;
        }
      }
      let size: number = 0;
      try {
        size = fs.statSync(path).size;
      } catch (error) {
        const err = error as BusinessError;
        this.trace(`stat FAILED code=${err.code} msg=${err.message}`);
      }
      this.localFd = fd;
      player.fdSrc = { fd: fd, offset: 0, length: size };
      this.trace(`local fdSrc fd=${fd} size=${size}`);
      hilog.info(DOMAIN, TAG, 'local fdSrc fd=%{public}d size=%{public}d', fd, size);
    } else {
      this.trace(`remote load url=${url}`);
      player.url = url;
    }
    const reachedInit: boolean = await this.waitForState(player, 'initialized', 4000);
    this.trace(`init=${reachedInit} state=${player.state}`);
    if (!reachedInit && player.state !== 'prepared') {
      throw new Error(`player not initialized, state=${player.state}`);
    }
    // 显式 prepare：initialized -> prepared，之后才会真正拉流解码
    await player.prepare();
    await this.waitForState(player, 'prepared', 3000);
    hilog.info(DOMAIN, TAG, 'prepared seq=%{public}d duration=%{public}d state=%{public}s',
      trackSeq, player.duration, player.state);

    this.durationMs = player.duration > 0 ? player.duration : this.durationMs;
    // 锁屏 / 实况窗：先把这首的元数据推过去（封面、歌名、歌手）
    await this.pushTrackMeta(options, trackSeq);
    if (player.state === 'prepared') {
      this.currentTimeMs = startPositionMs;
      let onFx = false;
      // 均衡 / 空间音效开着、文件又已经在本机（本地曲目或已缓存）：先在成品上开播。
      // 换源放在出声之前，切歌就不会「播一下停一下」，也不弹提示。
      if (this.fx.isActive() && (this.srcLocalPath.length > 0 || this.fx.hasCachedSource(this.srcRaw))) {
        onFx = await this.applyFxBeforePlay(autoPlay);
      }
      if (!onFx) {
        if (startPositionMs > 0) {
          await player.seek(startPositionMs, media.SeekMode.SEEK_CLOSEST);
        }
        if (this.pendingAutoPlay) {
          this.pendingAutoPlay = false;
          await player.play();
          hilog.info(DOMAIN, TAG, 'play started seq=%{public}d', trackSeq);
        }
        // 首次要下载的网络曲目只能等文件落地再处理：先唱原声，
        // 处理好的成品先存着，等拖动 / 暂停时再换源（中途不打断声音）
        if (this.fx.isActive()) {
          this.scheduleFx(1500, true);
        }
      }
    }
    this.scheduleWarm();
    return JSON.stringify({ trackSeq: trackSeq, ok: true, durationMs: this.durationMs });
  }

  /**
   * 开播前就把效果渲染好并换源：此时还没有声音，换源的停顿听不到。
   * 成功返回 true（播放器已经在成品上、按需自动开播）。
   */
  private async applyFxBeforePlay(autoPlay: boolean): Promise<boolean> {
    this.fxNotify = false;
    try {
      await this.refreshFx(false, true);
    } catch (error) {
      this.trace(`fx pre-play failed: ${error}`);
      return false;
    }
    if (this.bakedPath.length === 0 && this.pendingSwapPath.length > 0) {
      await this.flushPendingSwap();
    }
    if (this.bakedPath.length === 0) {
      return false;
    }
    this.pendingAutoPlay = false;
    const player: media.AVPlayer | null = this.player;
    if (autoPlay && player !== null && player.state === 'prepared') {
      try {
        await player.play();
      } catch (error) {
        const err = error as BusinessError;
        this.trace(`fx pre-play start failed: ${err.message}`);
      }
    }
    return true;
  }

  /**
   * 播放前补救授权：把「/storage/Users/currentUser/Music/a.mp3」反推成目录文档 URI，
   * 重新 persist + activate 一次。授权本来就在（用户选过这个目录）时几乎必然成功。
   */
  private async reviveGrant(filePath: string): Promise<boolean> {
    const cut: number = filePath.lastIndexOf('/');
    if (cut <= 0) {
      return false;
    }
    const dirPath: string = filePath.substring(0, cut);
    const uri: string = dirPath.startsWith('/storage/') ? `file://docs${dirPath}` : `file://${dirPath}`;
    const policy: fileShare.PolicyInfo = {
      uri: uri,
      operationMode: fileShare.OperationMode.READ_MODE
    };
    const policies: fileShare.PolicyInfo[] = [policy];
    try {
      await fileShare.persistPermission(policies);
      await fileShare.activatePermission(policies);
      this.trace(`revive grant ok uri=${uri}`);
      return true;
    } catch (error) {
      const err = error as BusinessError;
      this.trace(`revive grant failed code=${err.code} uri=${uri}`);
      try {
        await fileShare.activatePermission(policies);
        return true;
      } catch (activateError) {
        const actErr = activateError as BusinessError;
        this.trace(`revive activate failed code=${actErr.code}`);
        return false;
      }
    }
  }

  /** 虚拟媒体源 URL → 沙箱真实路径；不是该源就返回空串 */
  private mediaUrlToPath(url: string): string {
    const mark: string = '__melune/media?p=';
    const at: number = url.indexOf(mark);
    if (at < 0) {
      return '';
    }
    let path: string = '';
    try {
      path = decodeURIComponent(url.substring(at + mark.length));
    } catch (error) {
      return '';
    }
    const amp: number = path.indexOf('&');
    if (amp >= 0) {
      path = path.substring(0, amp);
    }
    if (path.startsWith('file://')) {
      try {
        path = new fileUri.FileUri(path).path;
      } catch (error) {
        path = path.substring(7);
      }
    }
    return path;
  }

  /** 本地音频：文档 URI / 沙箱路径，AVPlayer 一律用 fdSrc 播 */
  private isLocalSource(url: string): boolean {
    const u: string = url.trim();
    if (u.startsWith('http://') || u.startsWith('https://') || u.startsWith('blob:')
      || u.startsWith('data:') || u.startsWith('fd:')) {
      return false;
    }
    return u.startsWith('file://') || u.startsWith('content://')
      || u.startsWith('datashare://') || u.startsWith('/');
  }

  /** file:// 或文档 URI → 可 open 的真实路径 */
  private localPath(url: string): string {
    const u: string = url.trim();
    if (!u.startsWith('file://')) {
      return u;
    }
    try {
      const mapped: string = new fileUri.FileUri(u).path;
      if (mapped !== undefined && mapped.length > 0) {
        return mapped;
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'localPath FileUri failed: %{public}s', JSON.stringify(error));
    }
    return u.replace(/^file:\/\//, '');
  }

  private closeLocalFd(): void {    if (this.localFd >= 0) {
      try {
        fs.closeSync(this.localFd);
      } catch (error) {
        // fd 已失效，忽略
      }
      this.localFd = -1;
    }
  }

  private asText(value: Object | undefined): string {
    if (value === undefined || value === null) {
      return '';
    }
    return value.toString();
  }

  /** 桥参数可能是 number，也可能被包成对象/字符串，统一转成数字，别默默变成 0 */
  private asNumber(value: Object | undefined, fallback: number): number {
    if (value === undefined || value === null) {
      return fallback;
    }
    if (typeof value === 'number') {
      const num = value as number;
      return Number.isFinite(num) ? num : fallback;
    }
    const parsed = parseFloat(String(value));
    return Number.isFinite(parsed) ? parsed : fallback;
  }

  /** Web 传下来的 metadata 是扁平对象：{title, artist, album, coverUrl, durationMs} */
  private parseMeta(options: Record<string, Object>): TrackMetadataPayload {
    const meta: TrackMetadataPayload = {
      title: this.asText(options['title']),
      artist: this.asText(options['artist']),
      album: this.asText(options['album']),
      coverUrl: this.asText(options['coverUrl']),
      durationMs: this.durationMs
    };
    const rawDuration: Object | undefined = options['durationMs'];
    if (rawDuration !== undefined && rawDuration !== null) {
      meta.durationMs = rawDuration as number;
    }
    return meta;
  }

  /**
   * 卡片元数据整组替换：歌名 / 歌手 / 封面 / 当前歌词行必须同进同出。
   *
   * 以前是分字段各自 patch（歌名空就保留旧值、封面非空就换新值），而切歌时封面是
   * 「下载落盘就立刻 flush」、歌名却要等播放器 prepare 完才下来，于是中间那一两秒
   * 卡片上就是「新封面 + 上一首歌名」；如果新歌 meta 恰好为空，这个混搭还会一直挂着。
   */
  private applyCardMeta(meta: TrackMetadataPayload, seq: number): void {
    const hasInfo: boolean = meta.title !== '' || meta.artist !== '' || meta.coverUrl !== '';
    if (!hasInfo) {
      return;
    }
    if (seq > 0) {
      this.cardSeq = seq;
    }
    this.cardTitle = meta.title;
    this.cardArtist = meta.artist;
    this.cardCover = meta.coverUrl;
    this.cardLyric = '';
  }

  /** load() 时把曲目信息同步给锁屏控件与实况窗 */
  private async pushTrackMeta(options: Record<string, Object>, trackSeq: number): Promise<void> {
    let meta: TrackMetadataPayload = {
      title: '',
      artist: '',
      album: '',
      coverUrl: '',
      durationMs: this.durationMs
    };
    const raw: Object | undefined = options['metadata'];
    if (raw !== undefined && raw !== null) {
      meta = this.parseMeta(raw as Record<string, Object>);
      if (meta.durationMs <= 0) {
        meta.durationMs = this.durationMs;
      }
    }
    // 本地文件播放时 Web 端常常不推 metadata：歌名为空 -> 桌面卡片空标题、
    // 实况窗因为没有标题直接不创建（"实况窗/歌词滚动没了"就是卡在这）。
    // 用「歌手 - 歌名.ext」的文件名兜底，Web 之后补推真 meta 会整组覆盖。
    if (meta.title.length === 0 && meta.artist.length === 0 && this.srcLocalPath.length > 0) {
      const guess: TrackMetadataPayload = this.guessMetaFromPath(this.srcLocalPath);
      if (guess.title.length > 0) {
        guess.durationMs = meta.durationMs > 0 ? meta.durationMs : this.durationMs;
        meta = guess;
        this.trace(`meta guess ${guess.artist} - ${guess.title}`);
      }
    }
    this.applyCardMeta(meta, trackSeq);
    await this.lock.onTrack(meta, `melune:track:${trackSeq}`);
    await this.live.onTrack(meta.title, meta.artist, this.playing);
    this.pushCard(true);
  }

  /** 从本地文件名猜曲目信息：常见命名是「歌手 - 歌名.flac」，拆不出来就整体当歌名 */
  private guessMetaFromPath(path: string): TrackMetadataPayload {
    const meta: TrackMetadataPayload = {
      title: '',
      artist: '',
      album: '',
      coverUrl: '',
      durationMs: this.durationMs
    };
    if (path.length === 0) {
      return meta;
    }
    let base: string = path;
    const slash: number = base.lastIndexOf('/');
    if (slash >= 0) {
      base = base.substring(slash + 1);
    }
    try {
      base = decodeURIComponent(base);
    } catch (error) {
      // 文件名里本来就有 % 号时会解不开，保持原样
    }
    const dot: number = base.lastIndexOf('.');
    if (dot > 0) {
      base = base.substring(0, dot);
    }
    base = base.trim();
    const sep: number = base.indexOf(' - ');
    if (sep > 0) {
      meta.artist = base.substring(0, sep).trim();
      meta.title = base.substring(sep + 3).trim();
    } else {
      meta.title = base;
    }
    return meta;
  }

  /** 前端「锁屏歌词」或「车载蓝牙歌词」开着时会持续推当前歌词行 */
  private async setLiveLyric(options: Record<string, Object>): Promise<string> {
    const line: string = this.asText(options['line']);
    if (!this.lyricSyncEnabled && !this.btCarLyrics) {
      return '{}';
    }
    // 时间轴已经在跑：逐行推进交给原生，忽略 Web 的推送，
    // 避免两边抢同一个字段（Web 定时器在后台被节流时会推回旧行）
    if (this.timeline.size > 0) {
      return '{}';
    }
    await this.lock.onLyric(line);
    await this.live.onLyric(line);
    this.cardLyric = line;
    this.pushCard(false);
    return '{}';
  }

  /**
   * 接收整条歌词时间轴（Web 侧 setDesktopLyricsTimeline / setLyricTimeline）。
   * options: { lines: [{startMs, endMs?, text, translation?, ...}], offsetMs?, showTranslation? }
   */
  private setLyricTimeline(options: Record<string, Object>): string {
    const rawLines: Object | undefined = options['lines'];
    const offsetMs: number = options['offsetMs'] === undefined ? 0 : options['offsetMs'] as number;
    const list: LyricLineRec[] = [];
    if (rawLines !== undefined && rawLines !== null) {
      const arr: Object[] = rawLines as Object[];
      for (let i: number = 0; i < arr.length; i++) {
        const item: Record<string, Object> = arr[i] as Record<string, Object>;
        const startMs: number = item['startMs'] === undefined ? 0 : item['startMs'] as number;
        const text: string = this.asText(item['text']).trim();
        if (text.length === 0) {
          // 前奏 / 间奏的空行丢掉：保持上一句，不闪空
          continue;
        }
        const rec: LyricLineRec = { startMs: startMs, text: text };
        list.push(rec);
      }
    }
    this.timeline.setLines(list, offsetMs);
    this.lastTimelineLine = '';
    this.timelineLinePushes = 0;
    // 锁屏/播控中心的正解：把整曲歌词一次性拼成标准 LRC 交给系统，由系统按进度滚动。
    // 之前只逐行推"当前一句"，系统拿到的 LRC 时间戳重复且只有已唱过的行 → 解析失败。
    const docLines: LyricDocLine[] = [];
    for (let i: number = 0; i < list.length; i++) {
      const rec: LyricLineRec = list[i];
      const docLine: LyricDocLine = { startMs: rec.startMs + offsetMs, text: rec.text };
      docLines.push(docLine);
    }
    const docCount: number = this.lock.setLyricDocLines(docLines);
    this.trace(`lyricdoc ${docCount} lines`);
    hilog.info(DOMAIN, TAG, 'lyric timeline %{public}d lines offset=%{public}d',
      list.length, offsetMs);
    this.trace(`timeline ${list.length} lines offset=${offsetMs} seq=${this.trackSeq}`);
    // 立刻对齐一次，避免等下一个 timeUpdate（暂停时 timeUpdate 不来）
    this.syncTimelineLyric(this.currentTimeMs);
    return '{}';
  }

  /**
   * 原生歌词推进：timeUpdate（约 100ms 一次）里二分查当前行，
   * 行变了才推给锁屏 / 实况窗 / 桌面卡片，避免每 100ms 都跨进程刷一次。
   */
  private syncTimelineLyric(posMs: number): void {
    if (this.timeline.size === 0) {
      return;
    }
    if (!this.lyricSyncEnabled && !this.btCarLyrics) {
      return;
    }
    const line: string = this.timeline.lineAt(posMs);
    if (line === this.lastTimelineLine) {
      return;
    }
    this.lastTimelineLine = line;
    this.timelineLinePushes++;
    // 本地文件播放时 Web 常常不推 metadata，实况窗没有歌名就建不起来，
    // 这里拿播放器侧的曲目信息兜一次（内部会判断是否真有变化）。
    this.live.ensureTrack(this.cardTitle, this.cardArtist, this.playing);
    void this.lock.onLyric(line);
    void this.live.onLyric(line);
    this.cardLyric = line;
    this.pushCard(false);
    if (this.timelineLinePushes <= 5 || this.timelineLinePushes % 20 === 0) {
      hilog.info(DOMAIN, TAG, 'native lyric line #%{public}d %{public}s',
        this.timelineLinePushes, line.length > 18 ? line.substring(0, 18) : line);
      this.trace(`lyric#${this.timelineLinePushes} pos=${posMs} ${line.substring(0, 24)} lrc=${this.lock.lyricDocSize()} live=${this.live.stateText()}`);
    }
  }


  /**
   * Web 的「我喜欢」状态回传（当前曲目是否已收藏）。
   *
   * Web 在每次装曲成功后、以及 watch(isCurrentFavorite) 变化时都会调这个方法；
   * 以前原生没实现，等于把这条状态丢了。现在存下来并立刻推一次卡片，
   * 桌面卡片上的爱心就能跟 App 内保持一致（实心红心 = 已收藏）。
   */
  private setFavoriteState(options: Record<string, Object>): string {
    const raw: Object | undefined = options['favorite'];
    const favorite: boolean = raw === true || raw === 'true';
    if (favorite === this.cardFavorite) {
      return '{}';
    }
    this.cardFavorite = favorite;
    this.pushCard(true);
    return '{}';
  }

  private async updateMetadata(options: Record<string, Object>): Promise<string> {    const meta: TrackMetadataPayload = this.parseMeta(options);
    // 整组替换（见 applyCardMeta 注释）；seq 保持不变，真正的换曲序号由 load 设
    this.applyCardMeta(meta, 0);
    await this.lock.onMetadata(meta);
    await this.live.onTrack(meta.title, meta.artist, this.playing);
    this.pushCard(true);
    return '{}';
  }

  private setLyricSyncEnabled(options: Record<string, Object>): string {
    const enabled: boolean = options['enabled'] === undefined
      ? true : options['enabled'] as boolean;
    this.lyricSyncEnabled = enabled;
    if (!enabled && !this.btCarLyrics) {
      void this.lock.onLyric('');
      void this.live.onLyric('');
    }
    return '{}';
  }

  /**
   * 车载蓝牙歌词开关。原生侧只是记状态 + 通知 AVSession 换标题策略，
   * 真正的"歌词进车机"发生在 LockScreenSession.pushMetadata（title 换歌词行）。
   */
  private setBluetoothCarLyrics(options: Record<string, Object>): string {
    const enabled: boolean = options['enabled'] === undefined
      ? true : options['enabled'] as boolean;
    if (this.btCarLyrics === enabled) {
      return '{}';
    }
    this.btCarLyrics = enabled;
    hilog.info(DOMAIN, TAG, 'bluetooth car lyrics -> %{public}s', enabled ? 'on' : 'off');
    this.lock.setBluetoothCarLyrics(enabled);
    if (!enabled && !this.lyricSyncEnabled) {
      // 关闭后如果锁屏歌词也没开，就把歌词行清掉，标题立即还原成歌名
      void this.lock.onLyric('');
    }
    return '{}';
  }

  private async play(): Promise<string> {
    const player: media.AVPlayer = await this.ensurePlayer();
    this.userIntentPlay = true;
    this.interruptedWhilePlaying = false;
    const state: string = player.state;
    hilog.info(DOMAIN, TAG, 'play() called, state=%{public}s seq=%{public}d', state, this.trackSeq);
    if (state === 'prepared' || state === 'paused' || state === 'completed') {
      if (state === 'completed') {
        await player.seek(0, media.SeekMode.SEEK_CLOSEST);
      }
      await player.play();
    } else if (state === 'initialized') {
      // 还在 prepare 途中，等 prepared 回调再播
      this.pendingAutoPlay = true;
    } else if (state !== 'playing') {
      this.pendingAutoPlay = true;
    }
    return JSON.stringify({ ok: true });
  }

  private async pause(): Promise<string> {
    const player: media.AVPlayer = await this.ensurePlayer();
    if (player.state === 'playing') {
      await player.pause();
    }
    this.userIntentPlay = false;
    this.interruptedWhilePlaying = false;
    this.pendingAutoPlay = false;
    this.playing = false;
    // 暂停本来就断一下：顺手把「切歌时没敢换」的那份成品换上去，
    // 用户再点播放听到的就是带效果的声音了
    if (this.pendingSwapPath.length > 0) {
      // 先把真实播放位置抓准，换源后接着这一秒，不让进度条跳一下
      if (player.currentTime > 0) {
        this.currentTimeMs = player.currentTime;
      }
      const swapped = await this.flushPendingSwap(this.currentTimeMs);
      // 待换源那份没盖到当前位置：停下正好重新按这一处渲染一份（暂停时没人听，不打扰）
      if (!swapped && this.fx.isActive()) {
        void this.refreshFx(true, true);
      }
    }
    return JSON.stringify({ ok: true });
  }

  /**
   * 音频焦点被打断（来电、微信语音、别的音乐 App、导航播报…）：
   *  - PAUSE / STOP：系统已经把流静音/停了，这里只同步状态与 UI，**不改**用户意图位；
   *  - RESUME：打断结束，如果打断前是在放的就自己接着放（这就是「偶尔被顶一下就再也不响」的解药）；
   *  - DUCK / UNDUCK：压低音量再还原，不停播。
   */
  private onAudioInterrupt(player: media.AVPlayer, event: audio.InterruptEvent): void {
    // 换源过程中旧播放器被释放/新播放器抢焦点，会冒出自打断事件；
    // 这时候要是当真处理，就会推一次「暂停」给播控和车机（车机可能顺势切歌）。
    if (this.fxSwapping) {
      return;
    }
    const hint: audio.InterruptHint = event.hintType;
    if (hint === audio.InterruptHint.INTERRUPT_HINT_PAUSE
      || hint === audio.InterruptHint.INTERRUPT_HINT_STOP) {
      this.interruptedWhilePlaying = this.userIntentPlay || this.playing;
      this.playing = false;
      if (player.state === 'playing') {
        player.pause().catch((error: BusinessError) => {
          hilog.warn(DOMAIN, TAG, 'pause on interrupt failed: %{public}s', error.message);
        });
      }
      this.pushCard(true);
      void this.lock.onPlaybackState(false, this.currentTimeMs, this.durationMs);
      void this.live.onPlayState(false);
      this.emitState('paused');
      return;
    }
    if (hint === audio.InterruptHint.INTERRUPT_HINT_RESUME) {
      this.resumeAfterInterrupt(player);
      return;
    }
    if (hint === audio.InterruptHint.INTERRUPT_HINT_DUCK) {
      this.ducked = true;
      try {
        player.setVolume(this.volume * 0.2);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'duck failed: %{public}s', `${error}`);
      }
      return;
    }
    if (hint === audio.InterruptHint.INTERRUPT_HINT_UNDUCK) {
      this.ducked = false;
      try {
        player.setVolume(this.volume);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'unduck failed: %{public}s', `${error}`);
      }
    }
  }

  private resumeAfterInterrupt(player: media.AVPlayer): void {
    if (!this.interruptedWhilePlaying || !this.userIntentPlay) {
      this.interruptedWhilePlaying = false;
      return;
    }
    this.interruptedWhilePlaying = false;
    // 打断刚结束的瞬间播放器状态还在抖，等一拍再拉；拉之前再确认一次用户没手动暂停
    setTimeout(() => {
      if (!this.userIntentPlay) {
        return;
      }
      if (this.ducked) {
        // 打断前被压低过音量的，恢复时把音量还原，避免续播后一直是「小声模式」
        this.ducked = false;
        try {
          player.setVolume(this.volume);
        } catch (error) {
          hilog.warn(DOMAIN, TAG, 'unduck on resume failed: %{public}s', `${error}`);
        }
      }
      const state: string = player.state;
      if (state === 'paused' || state === 'prepared') {
        player.play().then(() => {
          hilog.info(DOMAIN, TAG, 'resume after interrupt ok');
        }).catch((error: BusinessError) => {
          hilog.warn(DOMAIN, TAG, 'resume after interrupt failed: %{public}s', error.message);
        });
      } else if (state === 'initialized' || state === 'idle') {
        this.pendingAutoPlay = true;
      }
    }, 200);
  }

  private async stop(): Promise<string> {
    const player: media.AVPlayer = await this.ensurePlayer();
    if (player.state !== 'idle') {
      await player.reset();
    }
    this.closeLocalFd();
    this.dropPendingSwap();
    this.playing = false;
    this.buffering = false;
    this.pendingAutoPlay = false;
    this.currentTimeMs = 0;
    this.userIntentPlay = false;
    this.interruptedWhilePlaying = false;
    return JSON.stringify({ ok: true });
  }

  private async seek(options: Record<string, Object>): Promise<string> {
    const positionMs: number = options['positionMs'] === undefined ? 0 : options['positionMs'] as number;
    const player: media.AVPlayer = await this.ensurePlayer();
    // 拖动本来就有一耳朵的断点：把切歌时没敢换的效果源在这一下换上去，
    // 用户感觉不到额外停顿，而且拖完就是带效果的声音
    if (this.pendingSwapPath.length > 0) {
      this.currentTimeMs = positionMs;
      const ok = await this.flushPendingSwap(positionMs);
      if (ok) {
        return JSON.stringify({ positionMs: positionMs });
      }
    }
    const state: string = player.state;
    if (state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed') {
      await player.seek(positionMs, media.SeekMode.SEEK_CLOSEST);
      this.currentTimeMs = positionMs;
    }
    // 待换源那份没盖住新位置（例如直接拖到中段）：按新位置重新渲染一份，
    // 下一次拖动 / 暂停时就能换上，中途仍然不打断声音
    if (!this.fxSwapping && this.fx.isActive() && this.bakedSig !== this.fx.signature()) {
      this.scheduleFx(400, true);
    }
    return JSON.stringify({ positionMs: positionMs });
  }

  private async setVolume(options: Record<string, Object>): Promise<string> {
    const volume: number = options['volume'] === undefined ? 1 : options['volume'] as number;
    this.volume = Math.max(0, Math.min(1, volume));
    const player: media.AVPlayer = await this.ensurePlayer();
    await player.setVolume(this.volume);
    return JSON.stringify({ volume: this.volume });
  }

  private async setSpeed(options: Record<string, Object>): Promise<string> {
    const speed: number = options['speed'] === undefined ? 1 : options['speed'] as number;
    this.speed = speed;
    const player: media.AVPlayer = await this.ensurePlayer();
    if (player.state === 'prepared' || player.state === 'playing' || player.state === 'paused') {
      await player.setSpeed(speed);
    }
    return JSON.stringify({ speed: speed });
  }

  private getState(): string {
    const player = this.player;
    return JSON.stringify({
      isPlaying: this.playing,
      isBuffering: this.buffering,
      currentTimeMs: player === null ? this.currentTimeMs : player.currentTime,
      durationMs: this.durationMs,
      volume: this.volume,
      speed: this.speed,
      repeatOne: false,
      trackSeq: this.trackSeq
    });
  }

  private getDiagnostics(): string {
    const live: DiagnosticsLiveInfo = {
      isPlaying: this.playing,
      isScreenOn: true,
      isAppInForeground: true,
      hasNativeSession: true,
      catalogSize: 0,
      queuedCount: 0
    };
    const report: DiagnosticsReport = {
      events: [],
      processExits: [],
      formattedText: `${this.fxLastError}\n${this.lock.coverDiagnostics()}`,
      live: live
    };
    return JSON.stringify(report);
  }

  private emitState(state: string): void {
    this.emit('stateChange', JSON.stringify({
      isPlaying: state === 'playing',
      isBuffering: state === 'initialized' || state === 'initializing',
      ended: state === 'completed',
      state: state,
      trackSeq: this.trackSeq,
      currentTimeMs: this.currentTimeMs,
      durationMs: this.durationMs
    }));
  }

  /**
   * 成品状态的自愈检查（每 2 秒最多一次）：
   * 1) 等补齐的那份已经补完整首 → 用交叉淡化把效果音接回来（整首都有声音）；
   * 2) 还没补完、又快播到头段末尾时 → 先淡回原声。
   *    头段只有前 fxCoverMs 有声音，后面是补齐前留的静音；宁可音效暂时失效，
   *    也不能让用户听着进度条走却没声音。
   */
  private guardFxTail(): void {
    if (this.fxFillTarget.length === 0 && this.bakedPath.length === 0) {
      return;
    }
    if (!this.playing || this.fxSwapping || this.baking) {
      return;
    }
    const now = Date.now();
    if (now - this.fxFillCheckAt < 2000) {
      return;
    }
    // 1) 补齐跑完了：整首效果音已经落盘
    if (this.fxFillTarget.length > 0 && this.fx.isFilled(this.fxFillTarget)) {
      this.fxFillCheckAt = now;
      const target = this.fxFillTarget;
      const sig = this.fxFillSig;
      const fullMs: number = this.durationMs > 0 ? this.durationMs : 0;
      if (this.fx.signature() !== sig) {
        // 参数已经换过一轮，这份成品过期了
        this.fxFillTarget = '';
        this.fxFillSig = '';
        this.fx.removeQuiet(target);
        return;
      }
      this.fxFillTarget = '';
      this.fxFillSig = '';
      if (this.bakedPath === target) {
        // 正在播的就是这份：整首填满了，解除末端守卫
        this.fxCoverMs = fullMs;
        this.trace('fx fill done on playing file');
        return;
      }
      const previous = this.bakedPath;
      this.fxCoverMs = fullMs;
      this.trace(`fx fill done, swap back to full ${target}`);
      void this.swapTo(target, previous).then((ok: boolean) => {
        if (ok) {
          this.bakedPath = target;
          this.bakedSig = sig;
          return;
        }
        // 接不回来（文件刚被清理等）：把这份废掉，拉回原声，绝不能停在 idle 没声音
        this.trace(`fx fill swap back failed, recover source ${target}`);
        this.fx.removeQuiet(target);
        const src = this.srcLocalPath.length > 0 ? this.srcLocalPath : this.srcRaw;
        void this.swapTo(src, '');
      });
      return;
    }
    // 2) 快播到空白区了，补齐还没跑完：先淡回原声（成品要留着，补齐跑完还得接回来）
    if (this.bakedPath.length === 0 || this.fxCoverMs <= 0) {
      return;
    }
    if (this.currentTimeMs < this.fxCoverMs - 3000) {
      return;
    }
    this.fxFillCheckAt = now;
    if (this.fx.isFilled(this.bakedPath)) {
      this.fxCoverMs = this.durationMs > 0 ? this.durationMs : this.fxCoverMs;
      return;
    }
    this.bakedPath = '';
    this.bakedSig = '';
    this.fxCoverMs = 0;
    this.trace(`fx tail not filled, recover to source at ${Math.round(this.currentTimeMs)}ms`);
    // 第三个参数传空：**不要删成品**。这份成品还在等 native 补齐，补完要靠它接回来；
    // 之前传 previous 把文件删了，补齐完成后接回失败，播放器被 reset 成 idle —— 就成了「没声音」。
    void this.swapTo(this.srcLocalPath.length > 0 ? this.srcLocalPath : this.srcRaw, '');
  }

  private emitTime(time: number): void {
    this.guardFxTail();
    this.emit('timeUpdate', JSON.stringify({
      currentTimeMs: time,
      durationMs: this.durationMs,
      isPlaying: this.playing,
      trackSeq: this.trackSeq,
      sampledAt: Date.now(),
      energy: 0.36
    }));
  }

  private emit(event: string, payload: string): void {
    const emitter = this.emitter;
    if (emitter === null) {
      return;
    }
    emitter.emit('EchoPlayer', event, payload);
  }
}
