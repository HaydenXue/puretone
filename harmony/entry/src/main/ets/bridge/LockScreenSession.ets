import { avSession } from '@kit.AVSessionKit';
import { wantAgent, WantAgent, common } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { BridgeEmitter } from './BridgeTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneSession';
const BUNDLE_NAME: string = 'com.melune.player';
/** 桌面卡片桥落盘的封面缓存（cacheDir 下），锁屏/车机取字节时作为最后兜底 */
const CARD_COVER_FILE: string = 'melune_card_cover.img';

/** Web 侧 load/updateMetadata 传下来的曲目信息 */
export interface TrackMetadataPayload {
  title: string;
  artist: string;
  album: string;
  coverUrl: string;
  durationMs: number;
}

/** 一条带时间戳的歌词（由 Web 的整条时间轴转进来） */
export interface LyricDocLine {
  startMs: number;
  text: string;
}

/**
 * 锁屏 / 控制中心的音乐控件（AVSession）。
 *
 * 说明：
 *  - AVPlayer 只是"放声音"，跟系统的媒体面板没有任何关联；必须显式创建 AVSession
 *    并把 元数据（歌名/歌手/封面/歌词）+ 播放态（状态/进度/倍速）同步过去，
 *    锁屏、播控中心才会出现这个 App 的卡片。
 *  - 锁屏上的 播放/暂停/上一首/下一首/拖动进度 会以回调形式回到这里，
 *    这里不自己动播放器，而是把命令以 EchoPlayer.mediaCommand 事件推回 Web，
 *    由 Web 的 player store 走它原本的切歌/播放逻辑（队列、歌词、封面都在 Web 侧）。
 *  - singleLyricText 是系统锁屏歌词字段（AVMetadata，API 17+），
 *    前端在"锁屏歌词"开关打开时会持续调 setLiveLyric(line)，这里顺手写进去。
 *  - 播放中申请 AUDIO_PLAYBACK 长时任务，锁屏后不被冻结（API 20 起该类型要求必须有 AVSession，已满足）。
 */
export class LockScreenSession {
  private session: avSession.AVSession | null = null;
  private emitter: BridgeEmitter | null = null;
  private context: common.UIAbilityContext | null = null;
  private meta: TrackMetadataPayload = {
    title: '',
    artist: '',
    album: '',
    coverUrl: '',
    durationMs: 0
  };
  private lyric: string = '';
  /** 逐行拼出来的标准 LRC 文档（AVMetadata.lyric），系统/HiCar 据此做滚动歌词 */
  private lyricDoc: string[] = [];
  /**
   * 整曲 LRC 文档（正解）：播控中心/锁屏只认"一次性给的完整 LRC + 标准时间戳"，
   * 它自己按播放进度滚动，不需要应用逐行推。逐行推的 lyricDoc 只作为兜底。
   */
  private lyricDocText: string = '';
  /** 封面：车机（AVRCP）只认图片字节，mediaImage 必须给 PixelMap，URL 字符串它取不到 */
  private coverKey: string = '';
  private coverPix: image.PixelMap | null = null;
  /** 当前音频输出里有没有蓝牙（A2DP/SCO）：蓝牙下车机只吃"稳定的整包元数据"，不能按歌词逐句刷 */
  private bluetoothOut: boolean = false;
  private coverLoading: boolean = false;
  /** 解码中又换了歌：排队等当前这张解完接着解 */
  private nextCoverUrl: string = '';
  private playing: boolean = false;
  /**
   * 车载蓝牙歌词：AVRCP 只有 title / artist / album 三个文本位，没有歌词字段，
   * 所以播放中把 title 顶成当前歌词行、artist 顶成「歌名 - 艺人」，
   * 车机中控就会把这行当标题滚出来（与 Android 原版 EchoPlaybackService 同策略）。
   */
  private btCarLyrics: boolean = false;
  private positionMs: number = 0;
  private speed: number = 1;
  private assetId: string = 'melune:track:0';
  private creating: boolean = false;
  private continuousRunning: boolean = false;
  private keepAliveReady: boolean = false;
  private lastPositionPushAt: number = 0;
  /** 封面已经推给过哪一版：AVRCP 传图很重，同一张封面只发一次，别跟着每句歌词重传 */
  private imageSentKey: string = '';
  /** 同一张封面连续失败几次：失败两次就不再重试，避免每句歌词都去打一次网 / 解一次图 */
  private coverFailKey: string = '';
  private coverFailCount: number = 0;
  /** 车载歌词标题的最小推送间隔：蓝牙链路经不起每句歌词整包重推 */
  private lastLyricMetaAt: number = 0;
  /** 上次推下去的元数据指纹：内容没变就不重复 setAVMetadata */
  private lastMetaSig: string = '';
  /** 上次把用户操作投递给 Web 的时刻，用来量端到端响应 */
  private expectAckAt: number = 0;
  /**
   * 车机握手补推。
   * AVRCP 的封面不是手机"主动推"，而是车机连上后向手机要图（BIP/OBEX）。
   * 车机在切歌瞬间没来得及要，或者车机是播放中途才连上的，那一轮请求过去就再也没图了。
   * 所以每首歌起播后按 1.5s / 5s / 12s 各补推一次带封面的元数据（每次只是一包，不影响链路），
   * 另外蓝牙 A2DP 输出一接上立刻再补一包。
   */
  private coverHandshakeTimers: number[] = [];
  private routeManager: audio.AudioRoutingManager | null = null;
  /** 车机遥控命令触发的封面补推节流 */
  private lastRoutePushAt: number = 0;
  /** 诊断用：最近一次封面相关动作 */
  private coverTrace: string = 'none';

  attach(context: common.UIAbilityContext, emitter: BridgeEmitter): void {
    this.context = context;
    this.emitter = emitter;
    this.watchAudioRoute();
  }

  /**
   * 监听音频输出设备变化：蓝牙（A2DP/SCO）一接上就补推一次带封面的元数据。
   * 车机/蓝牙音箱大多是"先连蓝牙再开播"，也可能"播着播着才连上"，
   * 后一种情况下系统那侧已经错过一次封面握手，不补推就一直空着。
   */
  private watchAudioRoute(): void {
    if (this.routeManager !== null) {
      return;
    }
    try {
      const manager: audio.AudioRoutingManager = audio.getAudioManager().getRoutingManager();
      manager.on('deviceChange', audio.DeviceFlag.OUTPUT_DEVICES_FLAG,
        (action: audio.DeviceChangeAction) => {
          const devices: audio.AudioDeviceDescriptors = action.deviceDescriptors;
          let bluetooth: boolean = false;
          for (const dev of devices) {
            if (dev.deviceType === audio.DeviceType.BLUETOOTH_A2DP
              || dev.deviceType === audio.DeviceType.BLUETOOTH_SCO) {
              bluetooth = true;
              break;
            }
          }
          this.bluetoothOut = bluetooth;
          if (!bluetooth) {
            return;
          }
          hilog.info(DOMAIN, TAG, 'bluetooth output attached, re-push cover');
          this.coverTrace = `route-on@${Date.now()}`;
          void this.forceCoverPush();
        });
      this.routeManager = manager;
      hilog.info(DOMAIN, TAG, 'audio route watcher ready');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'route watcher failed %{public}s', err.message);
    }
  }

  /**
   * 主动查一次当前输出设备里有没有蓝牙。
   * 只靠 deviceChange 事件不够：蓝牙在应用启动前就连好的话，起播时事件早就过去了，
   * bluetoothOut 会一直是 false，封面就永远走不到"车机专用"那条路。
   */
  private async refreshBluetoothState(): Promise<void> {
    try {
      const routing = audio.getAudioManager().getRoutingManager();
      const rendererInfo: audio.AudioRendererInfo = {
        content: audio.ContentType.CONTENT_TYPE_MUSIC,
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      };
      const devices: audio.AudioDeviceDescriptors =
        await routing.getPreferOutputDeviceForRendererInfo(rendererInfo);
      let bluetooth: boolean = false;
      for (const dev of devices) {
        if (dev.deviceType === audio.DeviceType.BLUETOOTH_A2DP
          || dev.deviceType === audio.DeviceType.BLUETOOTH_SCO) {
          bluetooth = true;
          break;
        }
      }
      this.bluetoothOut = bluetooth;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'refresh bluetooth state failed %{public}s', err.message);
    }
  }

  /** 解封面并等它解完（最多等 timeoutMs），用来把"首包元数据"压到封面之后 */
  private async loadCoverAwait(url: string, timeoutMs: number): Promise<void> {
    if (url.length === 0) {
      return;
    }
    const task: Promise<void> = this.loadCover(url);
    let timer: number = -1;
    const timeout: Promise<void> = new Promise<void>((resolve: () => void) => {
      timer = setTimeout(() => {
        resolve();
      }, timeoutMs);
    });
    await Promise.race([task, timeout]);
    if (timer !== -1) {
      clearTimeout(timer);
    }
  }

  /** 忽略指纹去重，强制把带封面的元数据再推一包（封面没就绪就先触发解码） */
  private async forceCoverPush(): Promise<void> {
    await this.refreshBluetoothState();
    if (this.meta.coverUrl.length > 0 && this.coverPix === null && !this.coverLoading) {
      void this.loadCover(this.meta.coverUrl);
    }
    this.lastMetaSig = '';
    await this.pushMetadata(!this.btCarLyrics);
  }

  /** 起播后按固定节拍补推几包带封面的元数据，覆盖车机"错过握手"的情况 */
  private scheduleCoverHandshake(): void {
    this.clearCoverHandshake();
    const delays: number[] = [1500, 5000, 12000];
    for (const delay of delays) {
      const timer: number = setTimeout(() => {
        if (this.meta.coverUrl.length === 0) {
          return;
        }
        this.lastMetaSig = '';
        void this.pushMetadata(false);
      }, delay);
      this.coverHandshakeTimers.push(timer);
    }
  }

  private clearCoverHandshake(): void {
    for (const timer of this.coverHandshakeTimers) {
      clearTimeout(timer);
    }
    this.coverHandshakeTimers = [];
  }

  /** 封面链路诊断：设置页「播放诊断」会显示这段文字 */
  coverDiagnostics(): string {
    const size: number = this.coverPix === null ? 0 : 1;
    return `cover: pix=${size} bt=${this.bluetoothOut ? 1 : 0} loading=${this.coverLoading ? 1 : 0}`
      + ` sent=${this.imageSentKey.length > 0 ? 1 : 0} fails=${this.coverFailCount}`
      + ` key=${this.coverKey.length > 0 ? 'y' : 'n'} last=${this.coverTrace}`;
  }

  /** 曲目切换：正常场景先推元数据再补图；蓝牙（车机）场景要等封面就绪再推第一包 */
  async onTrack(meta: TrackMetadataPayload, assetId: string): Promise<void> {
    this.meta = meta;
    this.assetId = assetId;
    this.lyric = '';
    this.lastLyricMetaAt = 0;
    this.lyricDoc = [];
    this.lyricDocText = '';
    // 封面换了就重新解码成 PixelMap；解码完会自动再推一次元数据
    if (meta.coverUrl !== this.coverKey) {
      if (meta.coverUrl.length === 0) {
        this.coverKey = '';
        this.coverPix = null;
        this.imageSentKey = '';
      } else {
        void this.loadCover(meta.coverUrl);
      }
    }
    const session = await this.ensure();
    if (session === null) {
      return;
    }
    await this.refreshBluetoothState();
    // 车机（AVRCP）拿到"换曲"通知后会立刻查一次当前条目的属性，其中带 DefaultCoverArt 句柄；
    // 这一次查到的结果就是它认定的封面 —— 之后应用再怎么重推元数据，车机都不会重新取图。
    // 所以蓝牙场景下不能先推一包"没有图的元数据"，必须把首包压到封面解好之后再发。
    if (this.bluetoothOut && meta.coverUrl.length > 0 && this.coverPix === null) {
      await this.loadCoverAwait(meta.coverUrl, 3000);
    }
    await this.pushMetadata();
    await this.pushPlaybackState();
    // 车机封面握手：起播后再补推几包，覆盖车机错过首次请求 / 中途才连上的情况
    this.coverTrace = `track@${Date.now()}`;
    this.scheduleCoverHandshake();
  }

  async onMetadata(meta: TrackMetadataPayload): Promise<void> {
    this.meta = meta;
    if (meta.coverUrl !== this.coverKey) {
      // 新歌没有封面时把上一张丢掉，否则会把上一首的图继续当成这首的封面推出去
      if (meta.coverUrl.length === 0) {
        this.coverKey = '';
        this.coverPix = null;
        this.imageSentKey = '';
      } else {
        void this.loadCover(meta.coverUrl);
      }
    }
    if (this.session === null) {
      return;
    }
    // 封面还没就绪（首次取字节偶发失败 / 解码失败）就重试一次；
    // dropCover 里记了失败次数，同一张图最多试两回，不会每句歌词都打一次网。
    if (meta.coverUrl.length > 0 && this.coverPix === null && !this.coverLoading) {
      void this.loadCover(meta.coverUrl);
    }
    await this.pushMetadata();
  }

  /** 播放 / 暂停 / 缓冲结束等状态变化 */
  async onPlaybackState(playing: boolean, positionMs: number, durationMs: number): Promise<void> {
    this.playing = playing;
    this.positionMs = positionMs;
    if (durationMs > 0) {
      this.meta.durationMs = durationMs;
    }
    if (this.expectAckAt > 0) {
      hilog.info(DOMAIN, TAG, 'remote ack in %{public}d ms (playing=%{public}s)',
        Date.now() - this.expectAckAt, playing);
      this.expectAckAt = 0;
    }
    const session = await this.ensure();
    if (session === null) {
      return;
    }
    // 车载歌词模式下标题取决于"是否在播"：暂停要把标题还原成歌名，恢复播放要顶回歌词行。
    // 注意不能只看 playingChanged：系统播控卡的暂停/播放是 remote() 先乐观改过 this.playing 的，
    // 等 onPlaybackState 回来时已经没有"变化"了，所以车载模式下每次状态变化都重推一次元数据。
    if (this.btCarLyrics) {
      await this.pushMetadata(false);
    }
    await this.pushPlaybackState();
    await this.syncContinuousTask(playing);
  }

  /** timeUpdate 每 100ms 一次，这里按 1s 节流，避免频繁跨进程调用 */
  async onPosition(positionMs: number): Promise<void> {
    this.positionMs = positionMs;
    if (this.session === null) {
      return;
    }
    const now: number = Date.now();
    if (now - this.lastPositionPushAt < 1000) {
      return;
    }
    this.lastPositionPushAt = now;
    await this.pushPlaybackState();
  }

  /**
   * 整曲歌词下发（正解）。
   * 官方要求：lyric 字段必须是"完整 + 标准 LRC"，且不能出现重复时间戳，
   * 否则系统解析失败、播控卡副标题只会显示歌手。这里做三件事：
   *   1) 丢掉空行与非 [mm:ss.xx] 开头的行（LRC 的 [ar:]/[ti:] 等 ID 标签）
   *   2) 相同时间戳只保留第一条（Web 侧有翻译行/重复行时会撞）
   *   3) 按 40KB 上限截断（官方限制，超了整条 lyric 直接失效）
   * 系统会自己在副标题位置按进度滚动，不需要应用逐行刷。
   */
  setLyricDocLines(lines: LyricDocLine[]): number {
    const rows: string[] = [];
    let lastStamp: string = '';
    for (const item of lines) {
      const raw: string = item.text ? item.text : '';
      const text: string = raw.trim();
      if (text.length === 0 || this.isJunkLyric(text)) {
        continue;
      }
      const stamp: string = this.lrcStamp(item.startMs);
      if (stamp === lastStamp) {
        continue;
      }
      lastStamp = stamp;
      rows.push(`${stamp}${text}`);
    }
    const doc: string = this.splitBySize(rows);
    if (doc === this.lyricDocText) {
      return rows.length;
    }
    this.lyricDocText = doc;
    hilog.info(DOMAIN, TAG, 'lyric doc %{public}d lines %{public}d chars', rows.length, doc.length);
    void this.pushMetadata();
    return rows.length;
  }

  /** 当前是否有整曲歌词（诊断用） */
  lyricDocSize(): number {
    return this.lyricDocText.length;
  }

  private lrcStamp(startMs: number): string {
    const totalMs: number = Math.max(0, Math.round(startMs));
    const totalSec: number = Math.floor(totalMs / 1000);
    const mm: number = Math.floor(totalSec / 60);
    const ss: number = totalSec % 60;
    const cs: number = Math.floor((totalMs % 1000) / 10);
    const mmText: string = mm < 10 ? `0${mm}` : `${mm}`;
    const ssText: string = ss < 10 ? `0${ss}` : `${ss}`;
    const csText: string = cs < 10 ? `0${cs}` : `${cs}`;
    return `[${mmText}:${ssText}.${csText}]`;
  }

  /** 按 40KB（UTF-8 下中文按 3 字节估）截断，宁可少给几句也不能整条失效 */
  private splitBySize(rows: string[]): string {
    const MAX_CHARS: number = 12000;
    let total: number = 0;
    const kept: string[] = [];
    for (const row of rows) {
      total += row.length + 2;
      if (total > MAX_CHARS) {
        break;
      }
      kept.push(row);
    }
    return kept.join('\r\n');
  }

  async onLyric(text: string): Promise<void> {
    if (this.lyric === text) {
      return;
    }
    this.lyric = text;
    // 逐行攒 LRC：每句用当前播放位置当时间戳，系统/HiCar 就能按进度滚动
    // 只在没有整曲文档时兜底（有整曲文档时逐行拼会产生重复时间戳，反而让系统解析失败）
    if (text.length > 0 && !this.isJunkLyric(text) && this.lyricDocText.length === 0) {
      this.appendLyricLine(text);
    }
    if (this.session === null) {
      return;
    }
    // 逐行推歌词时只动标题/单行文本：不带整曲 LRC 文档（封面仍然每包都带，否则系统会把
    // 播控卡/锁屏上的封面清空；320px 的 coverPix 是同一对象，不会被重复传）。
    if (this.btCarLyrics) {
      const now: number = Date.now();
      if (now - this.lastLyricMetaAt < 1200) {
        return;
      }
      this.lastLyricMetaAt = now;
    }
    await this.pushMetadata(false);
  }

  /** 过滤 LRC 头部标签与制作人员行（车机/播控卡上顶标题时会显得很脏） */
  private isJunkLyric(text: string): boolean {
    const t: string = text.trim();
    if (t.length === 0) {
      return true;
    }
    if (t.startsWith('[')) {
      return true;
    }
    const lower: string = t.toLowerCase();
    const keys: string[] = ['producer', 'composer', 'arranger', 'lyricist', 'songwriter',
      'mix', 'master', 'studio', 'opus', '作词', '作曲', '编曲', '制作人', '监制', '混音', '母带', '录音', '和声'];
    for (const k of keys) {
      if (lower.includes(k)) {
        return true;
      }
    }
    return false;
  }

  /** 把当前歌词行按 [mm:ss.xx] 追加进 LRC 文档（最多留 400 行，避免无限增长） */
  private appendLyricLine(text: string): void {
    const totalMs: number = Math.max(0, this.positionMs);
    const stamp: string = this.lrcStamp(totalMs);
    const last: string = this.lyricDoc.length > 0 ? this.lyricDoc[this.lyricDoc.length - 1] : '';
    if (last.startsWith(stamp) || last.endsWith(text)) {
      return;
    }
    this.lyricDoc.push(`${stamp}${text}`);
    if (this.lyricDoc.length > 400) {
      this.lyricDoc.splice(0, this.lyricDoc.length - 400);
    }
  }

  /**
   * 封面 → PixelMap。
   * 车机（蓝牙 AVRCP / BIP）不会去拉 URL，只吃图片字节，所以必须把封面解码成 PixelMap
   * 塞进 AVMetadata.mediaImage。取字节的顺序：
   *   1) 本地歌：封面地址是 WebView 内部资源地址（https://melune.local/__melune/media?p=<本地文件>），
   *      这个域名只在 ArkWeb 里有效，ArkTS 的 http 根本解析不了 —— 以前一律走 http，
   *      于是「本地歌永远没有封面」，车机上就是不显示图。现在按 p= 直接读文件。
   *   2) 网络歌：正常下载。
   *   3) 都失败：退到桌面卡片已经落好的那张缓存图（就是当前这首的封面）。
   */
  private async loadCover(url: string): Promise<void> {
    if (url.length === 0) {
      return;
    }
    if (this.coverLoading) {
      // 上一张还在解：记下来，等这张解完立刻接着解，快速切歌时不丢封面
      this.nextCoverUrl = url;
      return;
    }
    if (url === this.coverFailKey && this.coverFailCount >= 2) {
      return;
    }
    this.coverKey = url;
    this.coverLoading = true;
    try {
      const buffer: ArrayBuffer | null = await this.readCoverBytes(url);
      if (buffer === null) {
        hilog.warn(DOMAIN, TAG, 'cover bytes unavailable');
        this.dropCover(url);
        return;
      }
      const source: image.ImageSource = image.createImageSource(buffer);
      try {
        // 480×480：车机中控屏普遍 800×480 以上，320px 上去是糊的；
        // 480 的 JPEG 只有几十 KB，远低于 AVRCP 单张图片上限，蓝牙链路扛得住
        const pixel: image.PixelMap = await source.createPixelMap({
          desiredSize: { width: 480, height: 480 },
          desiredPixelFormat: image.PixelMapFormat.RGBA_8888
        });
        this.coverPix = pixel;
        this.coverKey = url;
        this.imageSentKey = '';
        this.coverFailKey = '';
        this.coverFailCount = 0;
        this.coverTrace = `decoded@${Date.now()}`;
        hilog.info(DOMAIN, TAG, 'cover pixelmap ready 480x480');
        void this.pushMetadata(false);
      } finally {
        source.release();
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cover decode failed %{public}s', err.message);
      this.dropCover(url);
    } finally {
      this.coverLoading = false;
      const next: string = this.nextCoverUrl;
      this.nextCoverUrl = '';
      if (next.length > 0 && next !== this.coverKey) {
        void this.loadCover(next);
      }
    }
  }

  /**
   * 这张封面没取到 / 没解开：把它从「已就绪」状态摘掉。
   * 不能留着上一首的 coverPix —— 否则下一包元数据会把旧封面当成新歌的图推出去。
   * 同时把元数据指纹清空，让下一次推送能重新带上正确的图。
   */
  private dropCover(url: string): void {
    if (this.coverKey === url) {
      this.coverKey = '';
    }
    this.coverPix = null;
    this.imageSentKey = '';
    this.imageSentKey = '';
    this.lastMetaSig = '';
    if (this.coverFailKey === url) {
      this.coverFailCount++;
    } else {
      this.coverFailKey = url;
      this.coverFailCount = 1;
    }
  }

  /** 从封面地址取出图片字节；逐级回退，全失败返回 null */
  private async readCoverBytes(url: string): Promise<ArrayBuffer | null> {
    const localPath: string = this.localMediaPath(url);
    if (localPath.length > 0) {
      const bytes: ArrayBuffer | null = this.readFileBytes(localPath);
      if (bytes !== null) {
        return bytes;
      }
    } else if (url.startsWith('http')) {
      const bytes: ArrayBuffer | null = await this.fetchBytes(url);
      if (bytes !== null) {
        return bytes;
      }
    } else {
      const path: string = url.startsWith('file://') ? new fileUri.FileUri(url).path : url;
      const bytes: ArrayBuffer | null = this.readFileBytes(path);
      if (bytes !== null) {
        return bytes;
      }
    }
    const ctx = this.context;
    if (ctx !== null) {
      return this.readFileBytes(`${ctx.cacheDir}/${CARD_COVER_FILE}`);
    }
    return null;
  }

  /** 从 ArkWeb 内部资源地址里取出本地文件路径；不是这类地址返回空串 */
  private localMediaPath(url: string): string {
    if (!url.includes('melune.local')) {
      return '';
    }
    const mark: string = 'p=';
    const at: number = url.indexOf(mark);
    if (at < 0) {
      return '';
    }
    let raw: string = url.substring(at + mark.length);
    const amp: number = raw.indexOf('&');
    if (amp >= 0) {
      raw = raw.substring(0, amp);
    }
    try {
      const path: string = decodeURIComponent(raw);
      return path.startsWith('/') ? path : '';
    } catch (error) {
      return '';
    }
  }

  private readFileBytes(path: string): ArrayBuffer | null {
    try {
      const stat = fs.statSync(path);
      if (stat.size <= 0) {
        return null;
      }
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
      fs.closeSync(file);
      return buffer;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cover read failed %{public}s', err.message);
      return null;
    }
  }

  private async fetchBytes(url: string): Promise<ArrayBuffer | null> {
    const request = http.createHttp();
    try {
      const response: http.HttpResponse = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 8000,
        readTimeout: 8000
      });
      if (response.responseCode === 200 && response.result !== undefined) {
        return response.result as ArrayBuffer;
      }
      hilog.warn(DOMAIN, TAG, 'cover http code=%{public}d', response.responseCode);
      return null;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cover http failed %{public}s', err.message);
      return null;
    } finally {
      request.destroy();
    }
  }

  async onSpeed(speed: number): Promise<void> {
    this.speed = speed;
    if (this.session === null) {
      return;
    }
    await this.pushPlaybackState();
  }

  /** 前端「车载蓝牙歌词（AVRCP）」开关切换：换策略后立刻重推一次元数据，不用等下一句歌词 */
  setBluetoothCarLyrics(enabled: boolean): void {
    if (this.btCarLyrics === enabled) {
      return;
    }
    this.btCarLyrics = enabled;
    hilog.info(DOMAIN, TAG, 'car lyric title mode %{public}s', enabled ? 'on' : 'off');
    void this.pushMetadata();
  }

  isBluetoothCarLyricsOn(): boolean {
    return this.btCarLyrics;
  }

  private async ensure(): Promise<avSession.AVSession | null> {
    const cached = this.session;
    if (cached !== null) {
      return cached;
    }
    const ctx = this.context;
    if (ctx === null) {
      return null;
    }
    if (this.creating) {
      return null;
    }
    this.creating = true;
    try {
      const session: avSession.AVSession = await avSession.createAVSession(ctx, 'melune_player', 'audio');
      session.on('play', () => {
        this.remote('play');
      });
      session.on('pause', () => {
        this.remote('pause');
      });
      session.on('stop', () => {
        this.remote('pause');
      });
      session.on('playNext', () => {
        this.remote('next');
      });
      session.on('playPrevious', () => {
        this.remote('previous');
      });
      session.on('seek', (time: number) => {
        this.remotePosition('seek', time);
      });
      session.on('fastForward', (time?: number) => {
        const step: number = time === undefined ? 15000 : time;
        this.remotePosition('seek', Math.min(this.meta.durationMs, this.positionMs + step));
      });
      session.on('rewind', (time?: number) => {
        const step: number = time === undefined ? 15000 : time;
        this.remotePosition('seek', Math.max(0, this.positionMs - step));
      });
      try {
        await session.setLaunchAbility(await this.buildWantAgent('nowplaying'));
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'setLaunchAbility failed: %{public}s', err.message);
      }
      // 必须 activate 才会成为"前台会话"：播控卡片能显示，但按钮指令不会回传到本进程
      try {
        await session.activate();
        hilog.info(DOMAIN, TAG, 'AVSession activated');
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'activate failed code=%{public}d %{public}s', err.code, err.message);
      }
      this.session = session;
      hilog.info(DOMAIN, TAG, 'AVSession created');
      await this.refreshBluetoothState();
      await this.pushMetadata();
      await this.pushPlaybackState();
      return session;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'createAVSession failed code=%{public}d %{public}s', err.code, err.message);
      return null;
    } finally {
      this.creating = false;
    }
  }

  private async buildWantAgent(open: string): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: BUNDLE_NAME,
          abilityName: 'EntryAbility',
          parameters: { melune_open: open }
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 20260225,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private async pushMetadata(withDoc: boolean = true): Promise<void> {
    const session = this.session;
    if (session === null) {
      return;
    }
    // 蓝牙（车机）场景：封面还在解码时先不发元数据包 ——
    // 车机对"这一包有没有图"是一次性判断，先发空的等于这首就没封面了；
    // 解码完成时 loadCover 自己会带着图补发一包，这里等着就行。
    if (this.bluetoothOut && this.meta.coverUrl.length > 0 && this.coverPix === null
      && this.coverLoading) {
      return;
    }
    // 车载歌词模式：Title 换成当前歌词行，Artist 换成「歌名 - 艺人」（歌名不丢）
    // 暂停 / 没有歌词行时回到正常元数据，避免车机把标题停在上一次那句歌词。
    const carTitle: boolean = this.btCarLyrics && this.playing && this.lyric.length > 0 && !this.isJunkLyric(this.lyric);
    let title: string = this.meta.title;
    let artist: string = this.meta.artist;
    if (carTitle) {
      title = this.lyric;
      artist = this.meta.artist.length > 0
        ? `${this.meta.title} - ${this.meta.artist}`
        : this.meta.title;
    }
    const data: avSession.AVMetadata = {
      assetId: this.assetId,
      title: title,
      artist: artist,
      album: this.meta.album,
      duration: this.meta.durationMs,
      // 有 prev/next 标识，播控面板才会显示上一首/下一首
      previousAssetId: 'melune:previous',
      nextAssetId: 'melune:next'
    };
    // 封面只发一次：AVRCP 传一张图要几十 KB，跟着每句歌词重传会把蓝牙链路堵死
    // （表现就是车机端卡顿、误判换歌、封面一直刷不出来）。
    // 同理不再甩 URL 字符串——车机取不到网图，仅本地文件才有意义，一律给 PixelMap。
    // 封面：setAVMetadata 是整包替换 —— 只要这一次不带 mediaImage，系统就会把播控中心 /
    // 锁屏音乐控件上的封面清掉。以前只在「每首歌第一包」带图，之后每句歌词、每次暂停恢复
    // 的推送都把封面抹掉了，表现就是下拉播控与锁屏「没有封面」。
    // 现在只要封面已就绪就每包都带：coverPix 始终是同一个 PixelMap 实例，系统按对象去重，
    // 车机那条 AVRCP/BIP 链路不会因为「每包都带」而重复传图。
    let sentImage: boolean = false;
    if (this.meta.coverUrl.length > 0 && this.coverPix !== null
      && this.coverKey === this.meta.coverUrl) {
      data.mediaImage = this.coverPix;
      sentImage = true;
    }
    // 整曲 LRC 文档只在切歌时推一次；逐行推送时带上它等于每句都重传几 KB
    // （车载走蓝牙时要省带宽，那一路仍然不带）。
    // 非车载必须每次都带：setAVMetadata 是整包替换，不带 lyric 就等于把系统里
    // 那份整曲歌词清掉 —— 表现就是"歌词不滚了，只剩锁屏胶囊上那一句"。
    const wantsDoc: boolean = withDoc || !this.btCarLyrics;
    if (wantsDoc) {
      if (this.lyricDocText.length > 0) {
        data.lyric = this.lyricDocText;
      } else if (this.lyricDoc.length > 0) {
        data.lyric = this.lyricDoc.join('\r\n');
      }
    }
    if (this.lyric.length > 0 && !this.bluetoothOut) {
      data.singleLyricText = this.lyric;
    }
    // 蓝牙（车机）输出时元数据必须"稳"：车机拿到一包就按 AVRCP 去握手取封面（BIP/OBEX），
    // 只要中途又来一包内容不同的元数据，这次取图就会被作废重来 —— 逐句歌词推送会让它
    // 永远握不上手，表现就是"歌名能显示、封面一直是空的"（Android 上的 Salt Player /
    // 酷狗这类车机能出封面的播放器，车载那一侧都是整首歌只给一包稳定元数据）。
    // 所以：蓝牙期间不推 singleLyricText，指纹里也不含当前歌词行，整首歌只推切歌那一包；
    // 整曲 LRC 文档仍随包给一次（锁屏/播控中心照常滚动歌词，车机读不到不影响）。
    const sig: string = `${title}|${artist}|${this.meta.album}|${this.bluetoothOut ? 'bt' : this.lyric}|${wantsDoc ? this.lyricDocText.length : -1}|${sentImage ? 'i' : '-'}`;
    if (sig === this.lastMetaSig) {
      return;
    }
    this.lastMetaSig = sig;
    try {
      await session.setAVMetadata(data);
      if (sentImage) {
        this.imageSentKey = this.coverKey;
        this.coverTrace = `pushed@${Date.now()}`;
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      this.lastMetaSig = '';
      hilog.warn(DOMAIN, TAG, 'setAVMetadata failed code=%{public}d %{public}s', err.code, err.message);
    }
  }

  private async pushPlaybackState(): Promise<void> {
    const session = this.session;
    if (session === null) {
      return;
    }
    let state: avSession.PlaybackState = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
    if (this.playing) {
      state = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
    }
    const position: avSession.PlaybackPosition = {
      elapsedTime: this.positionMs,
      updateTime: Date.now()
    };
    const payload: avSession.AVPlaybackState = {
      state: state,
      speed: this.speed,
      position: position,
      duration: this.meta.durationMs
    };
    try {
      await session.setAVPlaybackState(payload);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'setAVPlaybackState failed code=%{public}d %{public}s', err.code, err.message);
    }
  }

  /** 播放中申请长时任务，暂停即取消：锁屏后系统不会冻结进程 */
  private async syncContinuousTask(playing: boolean): Promise<void> {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    if (playing && !this.continuousRunning) {
      this.continuousRunning = await this.startContinuousTask();
    } else if (!playing && this.continuousRunning) {
      await this.stopContinuousTask();
    }
  }

  /** 长时任务当前是否在跑（播放中才有） */
  isContinuousRunning(): boolean {
    return this.continuousRunning;
  }

  /** 保活能力是否已经跑通过一次（设置页显示「已放行」看这个，暂停后不会翻回「待放行」） */
  isKeepAliveReady(): boolean {
    return this.keepAliveReady || this.continuousRunning;
  }

  /**
   * 主动拉起长时任务（设置页「后台保活」按钮）。
   * 已启动时直接返回 true，不重复申请。
   */
  async ensureContinuousTask(): Promise<boolean> {
    if (this.continuousRunning) {
      return true;
    }
    if (this.context === null) {
      hilog.warn(DOMAIN, TAG, 'ensureContinuousTask: not attached');
      return false;
    }
    this.continuousRunning = await this.startContinuousTask();
    return this.continuousRunning;
  }

  async releaseContinuousTask(): Promise<void> {
    await this.stopContinuousTask();
  }

  /**
   * 四档回退，任何一档成功就停：
   *  1) ContinuousTaskRequest + 主体 AUDIO_PLAYBACK + 子类 AVSESSION（本机首选的"已接 AVSession"写法）
   *  2) 同主体 + 子类 AUDIO_PLAYBACK_NORMAL_NOTIFICATION
   *  3) 字符串模式 startBackgroundRunning(ctx, ['audioPlayback'], wantAgent)（需 module.json5 backgroundModes）
   *  4) 旧版 (ctx, BackgroundMode.AUDIO_PLAYBACK, wantAgent)
   */
  private async startContinuousTask(): Promise<boolean> {
    const ctx = this.context;
    if (ctx === null) {
      return false;
    }
    let agent: WantAgent;
    try {
      agent = await this.buildWantAgent('nowplaying');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'continuous task wantAgent failed code=%{public}d %{public}s',
        err.code, err.message);
      return false;
    }

    const subModes: backgroundTaskManager.BackgroundTaskSubmode[] = [
      backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_AVSESSION_AUDIO_PLAYBACK,
      backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_AUDIO_PLAYBACK_NORMAL_NOTIFICATION
    ];
    for (const subMode of subModes) {
      try {
        const request: backgroundTaskManager.ContinuousTaskRequest =
          new backgroundTaskManager.ContinuousTaskRequest();
        request.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_AUDIO_PLAYBACK];
        request.backgroundTaskSubmodes = [subMode];
        request.wantAgent = agent;
        await backgroundTaskManager.startBackgroundRunning(ctx, request);
        hilog.info(DOMAIN, TAG, 'continuous task started submode=%{public}d', subMode);
        this.keepAliveReady = true;
        return true;
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'continuous task submode %{public}d failed code=%{public}d %{public}s',
          subMode, err.code, err.message);
      }
    }

    try {
      await backgroundTaskManager.startBackgroundRunning(ctx, ['audioPlayback'], agent);
      hilog.info(DOMAIN, TAG, 'continuous task started via string mode audioPlayback');
      this.keepAliveReady = true;
      return true;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'continuous task string mode failed code=%{public}d %{public}s',
        err.code, err.message);
    }

    try {
      await backgroundTaskManager.startBackgroundRunning(
        ctx, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent);
      hilog.info(DOMAIN, TAG, 'continuous task started via legacy AUDIO_PLAYBACK');
      this.keepAliveReady = true;
      return true;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'continuous task legacy mode failed code=%{public}d %{public}s',
        err.code, err.message);
    }
    return false;
  }

  private async stopContinuousTask(): Promise<void> {
    const ctx = this.context;
    if (ctx === null || !this.continuousRunning) {
      this.continuousRunning = false;
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
      hilog.info(DOMAIN, TAG, 'continuous task stopped');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'stopBackgroundRunning failed code=%{public}d %{public}s',
        err.code, err.message);
    }
    this.continuousRunning = false;
  }

  private remote(command: string): void {
    const emitter = this.emitter;
    if (emitter === null) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'remote command %{public}s', command);
    // 乐观更新：先按用户意图把卡片图标翻过来（播放/暂停立即见效），
    // 等 Web/AVPlayer 真正切完再由 onPlaybackState 校正。
    if (command === 'play') {
      this.playing = true;
    } else if (command === 'pause') {
      this.playing = false;
    } else if (command === 'toggle') {
      this.playing = !this.playing;
    } else if (command === 'next' || command === 'previous') {
      this.playing = true;
      this.positionMs = 0;
    }
    this.expectAckAt = Date.now();
    void this.pushPlaybackState();
    // 车机发来遥控命令 = 蓝牙那条链路是活的：顺便补推一包带封面的元数据，
    // 让"先开播、后连车机"这种顺序也能把封面补上去（节流 3s，不影响链路）
    if (Date.now() - this.lastRoutePushAt > 3000) {
      this.lastRoutePushAt = Date.now();
      void this.forceCoverPush();
    }
    emitter.emit('EchoPlayer', 'mediaCommand', JSON.stringify({ command: command }));
  }

  private remotePosition(command: string, positionMs: number): void {
    const emitter = this.emitter;
    if (emitter === null) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'remote command %{public}s -> %{public}d', command, positionMs);
    // 拖动进度同样先按目标位置反馈，避免滑块回跳
    this.positionMs = positionMs;
    this.expectAckAt = Date.now();
    void this.pushPlaybackState();
    emitter.emit('EchoPlayer', 'mediaCommand',
      JSON.stringify({ command: command, positionMs: positionMs }));
  }
}

/** 全进程共用一份：播放器与「设置」页都要读同一个长时任务/播控状态 */
export const lockSession: LockScreenSession = new LockScreenSession();
