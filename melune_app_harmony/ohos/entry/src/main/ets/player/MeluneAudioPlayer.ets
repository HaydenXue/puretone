import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { fileUri } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'MeluneAudioPlayer';

/** timeUpdate 事件：与 Dart 侧 MeluneNativePlayer.events 的字段一一对应。 */
export interface MeluneTimeUpdate {
  type: string;
  trackSeq: number;
  currentTimeMs: number;
  durationMs: number;
  isPlaying: boolean;
}

/** stateChange 事件：播放/缓冲/播完。 */
export interface MeluneStateChange {
  type: string;
  isPlaying: boolean;
  isBuffering: boolean;
  ended: boolean;
  /** 哪一路 deck 的事件：双 deck 交叉淡化时旧 deck 还在响，通道层要按它把旧曲事件丢掉 */
  trackSeq: number;
}

/** 播放器当前对外状态，供 AVSession 同步。 */
export interface MelunePlaybackSnapshot {
  playing: boolean;
  buffering: boolean;
  positionMs: number;
  durationMs: number;
}

/**
 * 鸿蒙 AVPlayer 的薄封装：把 Flutter 侧的 loadAndPlay / play / pause / seek 语义
 * 落到 AVPlayer 的状态机上，并把 timeUpdate / stateChange 抛给通道层。
 *
 * 设计取舍：每次 load 都重建 AVPlayer（release 旧的再 create），不去啃
 * initialized/prepared 之间的复用细则，稳定优先；切歌本来就三五百毫秒一次。
 */
export class MeluneAudioPlayer {
  private player: media.AVPlayer | undefined = undefined;
  private seq: number = 0;
  private wantPlay: boolean = false;
  /** 最近一次 load 的源地址，用来判断「现在放的是不是就是这份成品」 */
  private sourceUrlValue: string = '';
  private loopOne: boolean = false;
  private speedValue: number = 1;
  private volumeValue: number = 1;
  private durationMs: number = 0;
  private positionMs: number = 0;
  private playing: boolean = false;
  private buffering: boolean = false;
  private tickTimer: number = -1;
  private releaseGuard: boolean = false;
  private localFd: number = -1;
  /** 当前选中的音频轨序号（多音轨资源才有意义，-1 表示默认轨） */
  private selectedAudioTrack: number = -1;
  private emitter: ((event: Object) => void) | undefined = undefined;

  setEmitter(f: (event: Object) => void): void {
    this.emitter = f;
  }

  /** file:// 或绝对路径 -> 真实文件路径；网络地址返回空串。 */
  private static toLocalPath(url: string): string {
    if (url.startsWith('file://')) {
      try {
        return new fileUri.FileUri(url).path;
      } catch (e) {
        return '';
      }
    }
    if (url.startsWith('/')) {
      return url;
    }
    return '';
  }

  snapshot(): MelunePlaybackSnapshot {
    return {
      playing: this.playing,
      buffering: this.buffering,
      positionMs: this.positionMs,
      durationMs: this.durationMs
    };
  }

  isPlaying(): boolean {
    return this.playing;
  }

  private emitEvent(event: Object): void {
    const f = this.emitter;
    if (f !== undefined) {
      f(event);
    }
  }

  private emitState(ended: boolean): void {
    const ev: MeluneStateChange = {
      type: 'stateChange',
      isPlaying: this.playing,
      isBuffering: this.buffering,
      ended: ended,
      trackSeq: this.seq
    };
    this.emitEvent(ev);
  }

  private emitTime(): void {
    const ev: MeluneTimeUpdate = {
      type: 'timeUpdate',
      trackSeq: this.seq,
      currentTimeMs: Math.round(this.positionMs),
      durationMs: Math.round(this.durationMs),
      isPlaying: this.playing
    };
    this.emitEvent(ev);
  }

  private startTick(): void {
    if (this.tickTimer !== -1) {
      return;
    }
    // AVPlayer 的 timeUpdate 只保证“播放中会来”，节奏不固定；自己按 250ms 拉一次
    // currentTime，歌词逐字和高亮才不会一顿一顿。
    this.tickTimer = setInterval(() => {
      const p = this.player;
      if (p === undefined || !this.playing) {
        return;
      }
      this.positionMs = p.currentTime;
      const d = p.duration;
      if (d > 0) {
        this.durationMs = d;
      }
      this.emitTime();
    }, 250);
  }

  private stopTick(): void {
    if (this.tickTimer !== -1) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
  }

  private speedOf(x: number): media.PlaybackSpeed {
    if (x <= 0.4) {
      return media.PlaybackSpeed.SPEED_FORWARD_0_25_X;
    }
    if (x <= 0.6) {
      return media.PlaybackSpeed.SPEED_FORWARD_0_50_X;
    }
    if (x <= 0.87) {
      return media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
    }
    if (x <= 1.12) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
    }
    if (x <= 1.37) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
    }
    if (x <= 1.6) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
    }
    if (x <= 1.87) {
      return media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
    }
    return media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
  }

  /** 等 AVPlayer 落到目标状态：Promise 回得比状态机早，只能轮询。 */
  private async waitForState(p: media.AVPlayer, target: string): Promise<void> {
    for (let i = 0; i < 60; i++) {
      if (p.state === target) {
        return;
      }
      if (p.state === 'error' || p.state === 'released') {
        return;
      }
      await new Promise<void>((resolve: (v: void) => void) => {
        setTimeout(() => {
          resolve();
        }, 25);
      });
    }
    hilog.warn(0x0D00, TAG, `wait state ${target} timeout, now=${p.state}`);
  }

  private bind(p: media.AVPlayer): void {
    p.on('error', (err: BusinessError) => {
      hilog.error(0x0D00, TAG, `avplayer error ${err.code} ${err.message}`);
      this.playing = false;
      this.buffering = false;
      this.stopTick();
      this.emitState(false);
    });
    p.on('stateChange', (state: media.AVPlayerState, reason: media.StateChangeReason) => {
      hilog.info(0x0D00, TAG, `state=${state} reason=${reason}`);
      if (state === 'playing') {
        this.playing = true;
        this.buffering = false;
        this.startTick();
        this.emitState(false);
      } else if (state === 'paused') {
        this.playing = false;
        this.stopTick();
        this.emitState(false);
      } else if (state === 'completed') {
        // 单曲循环交给这里判，AVPlayer 的 loop 在流媒体上不可靠
        if (this.loopOne) {
          p.seek(0);
          p.play();
        } else {
          this.playing = false;
          this.positionMs = this.durationMs;
          this.stopTick();
          this.emitState(true);
        }
      } else if (state === 'stopped' || state === 'released') {
        this.playing = false;
        this.stopTick();
        this.emitState(false);
      } else if (state === 'prepared') {
        const d = p.duration;
        if (d > 0) {
          this.durationMs = d;
        }
        this.emitState(false);
      }
    });
    p.on('timeUpdate', (t: number) => {
      this.positionMs = t;
    });
    p.on('durationUpdate', (d: number) => {
      if (d > 0) {
        this.durationMs = d;
      }
    });
    p.on('bufferingUpdate', (info: media.BufferingInfoType, value: number) => {
      if (info === media.BufferingInfoType.BUFFERING_START) {
        this.buffering = true;
        this.emitState(false);
      } else if (info === media.BufferingInfoType.BUFFERING_END) {
        this.buffering = false;
        this.emitState(false);
      }
    });
    p.on('audioInterrupt', (ev: audio.InterruptEvent) => {
      // 来电/导航播报：系统只会通知，不替我们暂停，这里按 loss/暂停提示处理
      hilog.info(0x0D00, TAG, `interrupt hint=${ev.hintType}`);
    });
  }

  /** 释放当前 AVPlayer；切歌与退出都走这里。 */
  async release(): Promise<void> {
    this.stopTick();
    const p = this.player;
    this.player = undefined;
    this.sourceUrlValue = '';
    this.playing = false;
    this.buffering = false;
    this.selectedAudioTrack = -1;
    if (this.localFd >= 0) {
      try {
        fs.closeSync(this.localFd);
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'close local fd failed');
      }
      this.localFd = -1;
    }
    if (p === undefined) {
      return;
    }
    this.releaseGuard = true;
    try {
      p.off('stateChange');
      p.off('timeUpdate');
      p.off('durationUpdate');
      p.off('bufferingUpdate');
      p.off('error');
      p.off('audioInterrupt');
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'off listeners failed');
    }
    try {
      await p.release();
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(0x0D00, TAG, `release failed ${err.code}`);
    }
    this.releaseGuard = false;
  }

  /**
   * 载入一首歌并（可选）立即播放。
   * @param headers 需要鉴权的平台音源（酷狗/咪咕等）要把请求头一起带上
   */
  async load(
    url: string,
    headers: Record<string, string>,
    startPositionMs: number,
    autoPlay: boolean,
    trackSeq: number
  ): Promise<boolean> {
    await this.release();
    this.seq = trackSeq;
    this.sourceUrlValue = url;
    this.wantPlay = autoPlay;
    this.positionMs = startPositionMs > 0 ? startPositionMs : 0;
    this.durationMs = 0;
    this.buffering = true;
    try {
      const p: media.AVPlayer = await media.createAVPlayer();
      this.player = p;
      this.bind(p);
      // 本地曲目走 fdSrc（沙箱/用户目录里的音频不能用 http 源喂），网络曲目才用 MediaSource
      const localPath = MeluneAudioPlayer.toLocalPath(url);
      if (localPath.length > 0) {
        try {
          const f = fs.openSync(localPath, fs.OpenMode.READ_ONLY);
          this.localFd = f.fd;
          p.fdSrc = { fd: f.fd, offset: 0, length: fs.statSync(localPath).size };
        } catch (e) {
          hilog.error(0x0D00, TAG, 'open local audio failed');
          throw e as Error;
        }
      } else {
        const source: media.MediaSource = media.createMediaSourceWithUrl(url, headers);
        await p.setMediaSource(source);
      }
      // setMediaSource 的 Promise 先回、状态机后到 initialized，audioRendererInfo 与
      // prepare 都必须在这个状态之后调，否则会报 5400102（Operate Not Permit）。
      await this.waitForState(p, 'initialized');
      // 走音乐流，别落到通话音量上
      const rendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      };
      try {
        p.audioRendererInfo = rendererInfo;
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'set audioRendererInfo failed');
      }
      await p.prepare();
      await this.waitForState(p, 'prepared');
      try {
        await p.setVolume(this.volumeValue);
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'setVolume after prepare failed');
      }
      try {
        p.setSpeed(this.speedOf(this.speedValue));
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'setSpeed after prepare failed');
      }
      const d = p.duration;
      if (d > 0) {
        this.durationMs = d;
      }
      if (startPositionMs > 0) {
        p.seek(startPositionMs, media.SeekMode.SEEK_CLOSEST);
        this.positionMs = startPositionMs;
      }
      this.emitState(false);
      if (autoPlay) {
        await p.play();
      }
      return true;
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(0x0D00, TAG, `load failed ${err.code} ${err.message}`);
      this.buffering = false;
      this.playing = false;
      this.emitState(false);
      return false;
    }
  }

  /** 有没有真的加载着一路音源（卡片冷启播控据此决定是「原生直接播」还是「让 Dart 续播上一首」） */
  hasSource(): boolean {
    return this.player !== undefined;
  }

  /** 当前这路音源的地址（成品才是 fx 的 wav 路径，原声是网络/本地地址） */
  sourceUrl(): string {
    return this.sourceUrlValue;
  }

  /**
   * 在多音轨资源里选第 audioIndex 条**音频**轨（酷狗 magic_acappella 的 MKV：0 伴奏 / 1 人声）。
   * getTrackDescription 给的是全局轨道号（可能混着视频轨），这里先挑出音频轨再按序取。
   */
  async selectAudioTrack(audioIndex: number): Promise<boolean> {
    const p = this.player;
    if (p === undefined || audioIndex < 0) {
      return false;
    }
    try {
      const list: media.MediaDescription[] = await p.getTrackDescription();
      const audio: number[] = [];
      for (let i = 0; i < list.length; i++) {
        const d = list[i];
        const type = Number(d[media.MediaDescriptionKey.MD_KEY_TRACK_TYPE]);
        // MD_KEY_TRACK_TYPE 是数值，MediaType.MEDIA_TYPE_AUD = 0 即音频轨
        if (type === media.MediaType.MEDIA_TYPE_AUD) {
          audio.push(Number(d[media.MediaDescriptionKey.MD_KEY_TRACK_INDEX]));
        }
      }
      if (audio.length <= audioIndex) {
        return false;
      }
      const targetIndex = audio[audioIndex];
      await p.selectTrack(targetIndex);
      this.selectedAudioTrack = audioIndex;
      hilog.info(0x0D00, TAG, `select audio track ${audioIndex} -> index ${targetIndex}`);
      return true;
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(0x0D00, TAG, `select audio track failed ${err.code}`);
      return false;
    }
  }

  async play(): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      if (p.state === 'completed' || p.state === 'stopped') {
        p.seek(0);
        this.positionMs = 0;
      }
      await p.play();
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(0x0D00, TAG, `play failed ${err.code} ${err.message}`);
    }
  }

  async pause(): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      await p.pause();
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'pause failed');
    }
  }

  async stop(): Promise<void> {
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      await p.stop();
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'stop failed');
    }
    this.stopTick();
  }

  seekTo(positionMs: number): void {
    const p = this.player;
    const target = positionMs < 0 ? 0 : positionMs;
    this.positionMs = target;
    if (p === undefined) {
      return;
    }
    try {
      p.seek(target, media.SeekMode.SEEK_CLOSEST);
      this.emitTime();
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'seek failed');
    }
  }

  setVolume(v: number): void {
    this.volumeValue = v < 0 ? 0 : (v > 1 ? 1 : v);
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      p.setVolume(this.volumeValue);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'setVolume failed');
    }
  }

  setSpeed(x: number): void {
    this.speedValue = x;
    const p = this.player;
    if (p === undefined) {
      return;
    }
    try {
      p.setSpeed(this.speedOf(x));
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'setSpeed failed');
    }
  }

  setRepeatOne(enabled: boolean): void {
    this.loopOne = enabled;
    const p = this.player;
    if (p !== undefined) {
      try {
        p.loop = enabled;
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'set loop failed');
      }
    }
  }

  wantAutoPlay(): boolean {
    return this.wantPlay;
  }
}
