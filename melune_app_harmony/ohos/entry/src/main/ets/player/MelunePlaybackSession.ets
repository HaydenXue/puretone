import { avSession as AVSessionManager } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent as WantAgentManager, WantAgent } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { fileUri } from '@kit.CoreFileKit';
import fs from '@ohos.file.fs';
import http from '@ohos.net.http';

const TAG: string = 'MeluneSession';
const BUNDLE: string = 'com.melune.player';

/** 逐句歌词包最小间隔：推太密系统会不停重解析整份 LRC、锁屏那一行就一直在闪 */
const LYRIC_LINE_GAP_MS: number = 1000;
/** 进度最小重推间隔：播控中心按 updateTime 自己插值，逐帧推只会让它整块重绘 */
const POS_GAP_MS: number = 1000;
/**
 * 本地位置与系统插值位置的容差。
 * 以前每 1s 无条件把本地位置推上去，而本地位置（AVPlayer 快照）本身比系统按 updateTime
 * 插值出来的进度略滞后 100~400ms —— 于是每秒都把进度条往回拉一点，肉眼就是「进度条来回跳」。
 * 现在只在偏差超过这个容差（真跳转/真掉帧）时才补推，平时完全交给系统插值。
 */
const POS_DRIFT_MS: number = 1500;
/**
 * 位置心跳：偏差不大时也每 5s 补推一次，把系统插值重新对齐到真实进度。
 * 推的值会先按「系统已插值到的位置」做单调钳位，所以心跳本身不会让进度条回跳。
 */
const POS_HEARTBEAT_MS: number = 5000;
/** 本地位置比系统插值「往回」超过这个量，就当成用户拖动/回到开头，重新锚定而不是钳位 */
const SEEK_RESET_MS: number = 3000;

/** 播控中心/锁屏/耳机按键发来的命令，由通道层接到 Dart。 */
export interface MeluneMediaCommands {
  play: () => void;
  pause: () => void;
  next: () => void;
  prev: () => void;
  seek: (ms: number) => void;
}

/**
 * 后台播放三件套（缺一样退到后台就被系统掐掉）：
 * 1) audio 类型的 AVSession，且必须由长生命周期对象持有 + activate；
 * 2) setBackgroundPlayMode(ENABLE_BACKGROUND_PLAY)；
 * 3) AUDIO_PLAYBACK 长时任务。
 * 锁屏/播控中心的封面、标题、进度也都靠这里的 AVMetadata / AVPlaybackState。
 */
export class MelunePlaybackSession {
  private session: AVSessionManager.AVSession | undefined = undefined;
  private ctx: common.UIAbilityContext | undefined = undefined;
  private cmds: MeluneMediaCommands | undefined = undefined;
  private creating: boolean = false;
  private running: boolean = false;
  private starting: boolean = false;
  private metaKey: string = '';
  private lastPushAt: number = 0;
  private lastPlayingPushed: boolean = false;
  /** 锁屏/播控中心封面：封面只解码一次成 PixelMap，之后每包元数据都带着它 */
  private coverPix: image.PixelMap | undefined = undefined;
  /** 上一次推给系统的位置（毫秒），用来算「系统现在以为播到哪」；-1 表示还没推过 */
  private lastPushPosMs: number = -1;
  /** 最后一次拿到的有效时长：播放器刚 load 完那几帧时长是 0，不能拿 0 去覆盖系统已有的总长 */
  private lastDurationMs: number = 0;
  private coverKey: string = '';
  private coverLoading: boolean = false;
  private coverUrl: string = '';
  /** 整曲 LRC 文档（AVMetadata.lyric），系统据此在锁屏滚动歌词 */
  private lyricDoc: string = '';
  /** 当前这一句（AVMetadata.singleLyricText），锁屏胶囊就显示它 */
  private lyricLine: string = '';
  private metaSig: string = '';
  private lastLyricAt: number = 0;
  /**
   * 已经「停播并收摊」。置位后 updateState / pushPosition 一律不推，
   * 否则停止播放时播放器最后那几帧 playing=false 会把状态又推成 PAUSE，
   * 系统媒体胶囊就在状态栏上复活、一直显示上一首 —— 用户报的「实况窗残留」。
   */
  private stopped: boolean = false;
  /**
   * 会话是否处于 activate 状态。停播收摊时会 deactivate（这是唯一能让系统媒体胶囊
   * 真正从状态栏消失的手段），下次播放前必须重新 activate，否则推什么系统都不认。
   */
  private active: boolean = true;
  /**
   * 真正推给系统的那一句。限流只能「延后」，绝不能「跳过」：
   * 以前拿 lyricLine 判重，限流里提前 return 会把这句永久丢掉，
   * 锁屏歌词就慢一句、甚至卡住不动 —— 用户看到的就是「歌词跟进度不同步」。
   */
  private pushedLyric: string = '';
  private lyricTimer: number = -1;
  private title: string = '';
  private artist: string = '';
  private album: string = '';
  private durationMs: number = 0;
  /**
   * 「胶囊显示歌词」。实测（Mate 90 Pro，r52）状态栏媒体胶囊会有两条跑马灯：
   * 主行吃 title，副行吃 subtitle；把当前句塞进 subtitle 就能在胶囊里滚动显示，
   * 而 title 仍然是歌名 —— 这比把歌词顶到 title 更好，锁屏大标题不会被替换。
   * singleLyricText 继续只服务锁屏/蓝牙，不缺。
   */
  private capsuleLyric: boolean = true;

  init(ctx: common.UIAbilityContext): void {
    this.ctx = ctx;
    this.ensureSession();
  }

  setCommands(commands: MeluneMediaCommands): void {
    this.cmds = commands;
    this.ensureSession();
  }

  private ensureSessionAsync(): void {
    this.ensureSession().catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'ensureSession failed');
    });
  }

  private async ensureSession(): Promise<void> {
    if (this.session !== undefined || this.creating || this.ctx === undefined) {
      return;
    }
    this.creating = true;
    try {
      const s: AVSessionManager.AVSession =
        await AVSessionManager.createAVSession(this.ctx, 'MeluneV3Playback', 'audio');
      s.on('play', () => {
        const c = this.cmds;
        if (c !== undefined) {
          c.play();
        }
      });
      s.on('pause', () => {
        const c = this.cmds;
        if (c !== undefined) {
          c.pause();
        }
      });
      s.on('stop', () => {
        const c = this.cmds;
        if (c !== undefined) {
          c.pause();
        }
      });
      s.on('playNext', () => {
        const c = this.cmds;
        if (c !== undefined) {
          c.next();
        }
      });
      s.on('playPrevious', () => {
        const c = this.cmds;
        if (c !== undefined) {
          c.prev();
        }
      });
      s.on('seek', (time: number) => {
        const c = this.cmds;
        if (c !== undefined) {
          c.seek(time);
        }
      });
      await s.activate();
      this.active = true;
      try {
        await s.setBackgroundPlayMode(AVSessionManager.BackgroundPlayMode.ENABLE_BACKGROUND_PLAY);
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'setBackgroundPlayMode unsupported');
      }
      this.session = s;
      hilog.info(0x0D00, TAG, 'session ready');
      // 会话是异步建出来的：建好之后把当前这包元数据补推一次，
      // 否则冷启一次播放会一直没封面（推送那一刻 session 还是 undefined）。
      this.metaSig = '';
      this.pushMetadata();
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(0x0D00, TAG, `session create failed ${err.code} ${err.message}`);
    }
    this.creating = false;
  }

  private async startRunning(): Promise<void> {
    if (this.running || this.starting || this.ctx === undefined) {
      return;
    }
    this.starting = true;
    try {
      const info: WantAgentManager.WantAgentInfo = {
        wants: [
          {
            bundleName: BUNDLE,
            abilityName: 'EntryAbility'
          }
        ],
        actionType: WantAgentManager.OperationType.START_ABILITY,
        requestCode: 0,
        actionFlags: [WantAgentManager.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: WantAgent = await WantAgentManager.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(
        this.ctx, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent);
      this.running = true;
      hilog.info(0x0D00, TAG, 'background task on');
    } catch (e) {
      const err = e as BusinessError;
      // 9800005 = 长时任务已存在（并发申请），视为已在跑
      if (err.code === 9800005) {
        this.running = true;
      } else {
        hilog.error(0x0D00, TAG, `background task failed ${err.code} ${err.message}`);
      }
    }
    this.starting = false;
  }

  private async stopRunning(): Promise<void> {
    if (!this.running || this.ctx === undefined) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.ctx);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'background task off failed');
    }
    this.running = false;
  }

  /**
   * 暂停收卡的 2 分钟宽限期要靠这里撑住。
   * 实测：一暂停（音频停、胶囊撤）系统就把我们进程扔进 /Frozen，进程里的定时器全部停摆，
   * 所以「暂停满 2 分钟再收卡」在纯进程内定时器上根本走不完。暂停期间把长时任务继续挂着，
   * 进程才不会被冻，卡片的 2 分钟计时才有机会跑完、把最后一帧静止态推下去；收完立刻放掉。
   */
  async holdForCollapse(on: boolean): Promise<void> {
    if (on) {
      // 系统可能在音频停掉时已经把这枚长时任务收回了，而我们的 running 还停在 true，
      // startRunning() 会直接早退。这里先清标记再申请；真还在跑就吃 9800005 当成已在跑。
      this.running = false;
      await this.startRunning();
    } else {
      await this.stopRunning();
    }
  }

  /** 切歌时更新元数据（标题/歌手/专辑/时长/封面），锁屏与播控中心都读这里。 */  updateMetadata(title: string, artist: string, album: string, durationMs: number): void {
    this.ensureSessionAsync();
    // 有新歌进来就说明不是「停播收摊」状态了，状态推送重新放行
    this.stopped = false;
    const key = `${title}|${artist}|${album}`;
    if (key === this.metaKey) {
      return;
    }
    this.metaKey = key;
    this.title = title;
    this.artist = artist;
    this.album = album;
    this.durationMs = durationMs;
    // 换歌：进度锚点作废（新曲位置从 0 走），时长老值也别留着（否则新曲前几帧会被当成老时长）
    this.lastPushPosMs = -1;
    this.lastDurationMs = durationMs > 0 ? durationMs : 0;
    // 换歌：歌词与封面状态一起重置，避免把上一首的图和那句歌词推给新歌
    this.lyricDoc = '';
    this.lyricLine = '';
    this.resetLyricPushes();
    this.metaSig = '';
    if (this.coverUrl.length > 0 && this.coverUrl !== this.coverKey) {
      this.startCoverDecode(this.coverUrl);
    }
    this.pushMetadata();
  }

  /** 通道层把当前曲目的封面地址给我（可能是 file://、绝对路径或 http）。 */
  setCoverUrl(url: string): void {
    if (url === this.coverUrl) {
      return;
    }
    this.coverUrl = url;
    this.metaSig = '';
    if (url.length === 0) {
      this.coverPix = undefined;
      this.coverKey = '';
      this.pushMetadata();
      return;
    }
    this.startCoverDecode(url);
  }

  private startCoverDecode(url: string): void {
    this.loadCover(url).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'cover decode threw');
    });
  }

  /** 整曲歌词：lines 是 Dart 的 [{startMs,text,translation}]，拼成标准 LRC 给系统滚。 */
  setLyricLines(lines: Object[], offsetMs: number): void {
    const rows: string[] = [];
    let total: number = 0;
    for (let i = 0; i < lines.length; i++) {
      const raw: Object = lines[i];
      if (!(raw instanceof Map)) {
        continue;
      }
      const item = raw as Map<Object, Object>;
      const textRaw = item.get('text');
      if (textRaw === undefined || textRaw === null) {
        continue;
      }
      const text = `${textRaw}`.trim();
      if (text.length === 0) {
        continue;
      }
      const startRaw = item.get('startMs');
      let startMs = 0;
      if (typeof startRaw === 'number') {
        startMs = startRaw as number;
      }
      const stamp = Math.max(0, startMs - offsetMs);
      const mm = Math.floor(stamp / 60000);
      const ss = Math.floor((stamp % 60000) / 1000);
      const cs = Math.floor((stamp % 1000) / 10);
      const line = `[${this.pad2(mm)}:${this.pad2(ss)}.${this.pad2(cs)}]${text}`;
      rows.push(line);
      total += line.length + 2;
      // 官方限制 lyric 字段 40KB，超了整条失效；留 2KB 余量
      if (total > 38000) {
        break;
      }
    }
    const doc = rows.join('\r\n');
    if (doc === this.lyricDoc) {
      return;
    }
    this.lyricDoc = doc;
    this.metaSig = '';
    hilog.info(0x0D00, TAG, `lyric doc lines=${rows.length} chars=${doc.length}`);
    this.pushMetadata();
  }

  private pad2(v: number): string {
    return v < 10 ? `0${v}` : `${v}`;
  }

  /** 当前这一句：锁屏胶囊/播控中心那一行。 */
  setLyricLine(text: string): void {
    this.lyricLine = text;
    if (text === this.pushedLyric) {
      return;
    }
    // 逐句推送不能每帧都打一次 IPC，但也不能丢句：到窗口尾部补发最后一次，
    // 宁可晚 300ms 上屏，也不停在上一句。
    const now = Date.now();
    const wait = LYRIC_LINE_GAP_MS - (now - this.lastLyricAt);
    if (wait > 0) {
      if (this.lyricTimer === -1) {
        this.lyricTimer = setTimeout(() => {
          this.lyricTimer = -1;
          this.flushLyric();
        }, wait + 20);
      }
      return;
    }
    this.flushLyric();
  }

  private flushLyric(): void {
    const text = this.lyricLine;
    if (text === this.pushedLyric) {
      return;
    }
    this.pushedLyric = text;
    this.lastLyricAt = Date.now();
    if (text.length === 0) {
      return;
    }
    hilog.info(0x0D00, TAG, `singleLyricText=${text}`);
    this.metaSig = '';
    // 逐句包刻意不带 lyric 全曲文档：每句都重带一次，系统会把整份 LRC 重新解析、
    // 歌词视图从头重建 —— 表现就是锁屏卡片那一行不停闪。文档只在切歌/取到歌词时推一次。
    this.pushMetadata(true, false);
  }

  private resetLyricPushes(): void {
    this.pushedLyric = '';
    if (this.lyricTimer !== -1) {
      clearTimeout(this.lyricTimer);
      this.lyricTimer = -1;
    }
  }

  /**
   * 推元数据。setAVMetadata 是整包替换：只要这一包不带 mediaImage / lyric，
   * 系统就会把锁屏上已有的封面和整曲歌词清掉，所以每次都要全带。
   */
  private pushMetadata(withLine: boolean = true, withDoc: boolean = true): void {
    const s = this.session;
    if (s === undefined) {
      return;
    }
    const data: AVSessionManager.AVMetadata = {
      assetId: `${this.title}|${this.artist}`,
      title: this.title.length > 0 ? this.title : '弥音 3.0',
      artist: this.artist.length > 0 ? this.artist : '弥音 3.0',
      album: this.album,
      duration: this.durationMs > 0 ? this.durationMs : 0,
      previousAssetId: 'melune:previous',
      nextAssetId: 'melune:next'
    };
    const withImage = this.coverPix !== undefined && this.coverKey === this.coverUrl && this.coverUrl.length > 0;
    if (withImage) {
      data.mediaImage = this.coverPix;
    }
    if (withDoc && this.lyricDoc.length > 0) {
      data.lyric = this.lyricDoc;
    }
    const line: string = withLine ? this.lyricLine : '';
    if (line.length > 0) {
      data.singleLyricText = line;
      // 状态栏胶囊的副行走 subtitle（实测），主行仍是 title=歌名。
      // 关掉「胶囊显示歌词」时就不带 subtitle，胶囊回到只有歌名。
      if (this.capsuleLyric) {
        data.subtitle = line;
      }
    }
    const docTag: string = withDoc && this.lyricDoc.length > 0 ? `d${this.lyricDoc.length}` : '-';
    const sig = `${data.assetId}|${line}|${docTag}|${withImage ? 'i' : '-'}|${this.capsuleLyric ? 'c' : '-'}`;
    if (sig === this.metaSig) {
      return;
    }
    this.metaSig = sig;
    if (!this.active) {
      this.activateThen(s, () => {
        s.setAVMetadata(data).catch((e: BusinessError) => {
          hilog.warn(0x0D00, TAG, 'set meta failed');
        });
      });
      return;
    }
    s.setAVMetadata(data).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'set meta failed');
    });
  }

  /** Dart 设置页切换「状态栏胶囊显示歌词」：立刻重推一包元数据 */
  setCapsuleLyric(enabled: boolean): void {
    if (this.capsuleLyric === enabled) {
      return;
    }
    this.capsuleLyric = enabled;
    this.metaSig = '';
    this.pushMetadata();
  }

  /** 封面解码：480×480 的 JPEG 足够锁屏/播控中心清晰，也别把内存堆爆。 */
  private async loadCover(url: string): Promise<void> {
    if (url.length === 0 || this.coverLoading) {
      return;
    }
    this.coverLoading = true;
    try {
      const bytes = await this.readCoverBytes(url);
      if (bytes === undefined) {
        hilog.warn(0x0D00, TAG, 'cover bytes unavailable');
        return;
      }
      const source: image.ImageSource = image.createImageSource(bytes);
      try {
        const opts: image.DecodingOptions = {
          desiredSize: { width: 480, height: 480 }
        };
        this.coverPix = await source.createPixelMap(opts);
        this.coverKey = url;
        this.metaSig = '';
        hilog.info(0x0D00, TAG, 'cover pixelmap ready');
        this.pushMetadata();
      } finally {
        source.release();
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'cover decode failed');
    } finally {
      this.coverLoading = false;
    }
  }

  private async readCoverBytes(url: string): Promise<ArrayBuffer | undefined> {
    if (url.startsWith('http')) {
      try {
        const req = http.createHttp();
        const res = await req.request(url, {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.ARRAY_BUFFER,
          connectTimeout: 8000,
          readTimeout: 12000
        });
        req.destroy();
        const body = res.result;
        if (body instanceof ArrayBuffer) {
          return body;
        }
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'cover http failed');
      }
      return undefined;
    }
    let path = url;
    if (url.startsWith('file://')) {
      try {
        path = new fileUri.FileUri(url).path;
      } catch (e) {
        path = url.substring(7);
      }
    }
    try {
      const st = fs.statSync(path);
      const fd = fs.openSync(path, fs.OpenMode.READ_ONLY).fd;
      try {
        const buf = new ArrayBuffer(st.size);
        fs.readSync(fd, buf);
        return buf;
      } finally {
        fs.closeSync(fd);
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, `cover read failed ${path}`);
      return undefined;
    }
  }

  /** 推状态。会话被 deactivate 过就先激活再推，否则这一步会被系统静默丢掉。 */
  private applyState(state: AVSessionManager.AVPlaybackState): void {
    const s = this.session;
    if (s === undefined) {
      return;
    }
    if (!this.active) {
      this.activateThen(s, () => {
        s.setAVPlaybackState(state).catch((e: BusinessError) => {
          hilog.warn(0x0D00, TAG, 'set state failed');
        });
      });
      return;
    }
    s.setAVPlaybackState(state).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'set state failed');
    });
  }

  private activateThen(s: AVSessionManager.AVSession, then: () => void): void {
    s.activate().then(() => {
      this.active = true;
      hilog.info(0x0D00, TAG, 'session re-activated');
      then();
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'session re-activate failed');
    });
  }

  /**
   * 停播 / 退出播放器：把系统那枚媒体胶囊和锁屏卡一起收摊。
   *
   * 光推 PLAYBACK_STATE_STOP 不够 —— 实测系统还会把胶囊留在状态栏上显示上一首，
   * 所以 STOP 推完再 deactivate：胶囊随之消失，锁屏卡也撤掉。下次播放
   * （updateMetadata 里 stopped 复位 + applyState 自动 re-activate）照常回来。
   */
  clearNowPlaying(): void {
    this.stopped = true;
    this.lyricDoc = '';
    this.lyricLine = '';
    this.metaKey = '';
    this.metaSig = '';
    this.pushedLyric = '';
    this.resetLyricPushes();
    this.stopRunning().catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'stop running failed');
    });
    const s = this.session;
    if (s === undefined) {
      return;
    }
    const idle: AVSessionManager.AVPlaybackState = {
      state: AVSessionManager.PlaybackState.PLAYBACK_STATE_STOP,
      speed: 1,
      position: {
        elapsedTime: 0,
        updateTime: Date.now()
      }
    };
    s.setAVPlaybackState(idle).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, 'stop state failed');
    });
    // 收摊必须在 STOP 之后稍微错开一点，同一帧内 deactivate 会把 STOP 吞掉
    setTimeout(() => {
      const cur = this.session;
      if (cur === undefined || !this.stopped) {
        return;
      }
      cur.deactivate().then(() => {
        this.active = false;
        hilog.info(0x0D00, TAG, 'session deactivated, capsule removed');
      }).catch((e: BusinessError) => {
        hilog.warn(0x0D00, TAG, 'session deactivate failed');
      });
    }, 600);
  }

  /** 播放状态同步；playing 时顺带拉起长时任务。 */
  updateState(playing: boolean, positionMs: number, durationMs: number): void {
    this.ensureSessionAsync();
    if (this.stopped) {
      // 已停播收摊：播放器尾部那几帧 playing=false 不能把胶囊又推回来
      return;
    }
    const s = this.session;
    if (s === undefined) {
      return;
    }
    // 播放态没变时：只在「本地位置和系统按上次推送插值出来的位置差太多」才补推。
    // 每秒无条件推一次会把进度条每秒往回拉一点（本地快照比系统插值略滞后）——就是「进度条来回跳」。
    const nowMs: number = Date.now();
    const playbackChanged: boolean = playing !== this.lastPlayingPushed;
    if (!playbackChanged && nowMs - this.lastPushAt < POS_GAP_MS) {
      return;
    }
    // 位置只许往前走：系统已经按 updateTime 把进度插值到 expected 了，
    // 再推一个更小的值，进度条就会「往回缩一下」。
    let pushPos: number = positionMs > 0 ? Math.round(positionMs) : 0;
    if (!playbackChanged && this.lastPushPosMs >= 0) {
      const expected: number = playing
        ? this.lastPushPosMs + Math.max(0, nowMs - this.lastPushAt)
        : this.lastPushPosMs;
      if (playing && pushPos < expected) {
        const behind: number = expected - pushPos;
        if (behind <= SEEK_RESET_MS) {
          // 只是本地快照比插值滞后一点：钳到插值位，别让进度条回缩
          pushPos = expected;
        } else {
          // 明显往回 = 用户拖动/单曲循环回到 0：锚点作废，按真实位置重推
          this.lastPushPosMs = -1;
        }
      }
      if (this.lastPushPosMs >= 0) {
        const drift: number = Math.abs(pushPos - expected);
        if (drift < POS_DRIFT_MS && nowMs - this.lastPushAt < POS_HEARTBEAT_MS) {
          return;
        }
      }
    }
    // 时长老早拿到了就别再报 0：报 0 会让播控中心把进度条总长显示成 0（看着像进度条废了）
    const pushDur: number = durationMs > 0 ? durationMs
      : (this.lastDurationMs > 0 ? this.lastDurationMs : this.durationMs);
    if (durationMs > 0) {
      this.lastDurationMs = durationMs;
    }
    if (playing) {
      this.startRunning().catch((e: BusinessError) => {
        hilog.warn(0x0D00, TAG, 'startRunning failed');
      });
    }
    const state: AVSessionManager.AVPlaybackState = {
      state: playing ? AVSessionManager.PlaybackState.PLAYBACK_STATE_PLAY :
        AVSessionManager.PlaybackState.PLAYBACK_STATE_PAUSE,
      speed: 1,
      duration: pushDur > 0 ? pushDur : 0,
      position: {
        elapsedTime: pushPos,
        updateTime: Date.now()
      }
    };
    this.applyState(state);
    hilog.info(0x0D00, TAG, 'pos push e=%{public}d d=%{public}d play=%{public}s',
      pushPos, pushDur, `${playing}`);
    this.lastPushAt = nowMs;
    this.lastPushPosMs = pushPos;
    this.lastPlayingPushed = playing;
  }

  /** 进度推送限流：1 秒一次，别每一帧都走一次 IPC。 */
  pushPosition(positionMs: number, durationMs: number, playing: boolean): void {
    const now = Date.now();
    if (now - this.lastPushAt < 1000) {
      return;
    }
    this.updateState(playing, positionMs, durationMs);
  }

  async release(): Promise<void> {
    await this.stopRunning();
    const s = this.session;
    this.session = undefined;
    this.metaKey = '';
    this.metaSig = '';
    this.coverPix = undefined;
    this.coverKey = '';
    this.lyricDoc = '';
    this.lyricLine = '';
    this.lastPushPosMs = -1;
    this.lastDurationMs = 0;
    this.resetLyricPushes();
    if (s === undefined) {
      return;
    }
    try {
      await s.deactivate();
      await s.destroy();
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'release failed');
    }
  }
}
