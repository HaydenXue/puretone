import { commonEventManager, BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { fileIo } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0D00;
const TAG: string = 'MeluneCardBridge';

const ACTION_PLAY_PAUSE: string = 'com.melune.player.action.PLAY_PAUSE';
const ACTION_NEXT: string = 'com.melune.player.action.NEXT';
const ACTION_PREV: string = 'com.melune.player.action.PREV';
const ACTION_FAVORITE: string = 'com.melune.player.action.FAVORITE';

const STATE_FILE: string = 'melune_v3_card_state.json';
const FORMS_FILE: string = 'melune_v3_card_forms.json';
const COVER_FILE: string = 'melune_v3_card_cover.img';
const COVER_STAMP_FILE: string = 'melune_v3_card_cover.stamp';
const HEARTBEAT_FILE: string = 'melune_v3_app_heartbeat';
const ACK_FILE: string = 'melune_v3_card_ack';
/** 卡片在 Dart 事件通道还没人听时按下的动作，落盘等 App 起来补执行 */
const PENDING_FILE: string = 'melune_v3_card_pending';

const TICK_MS: number = 1000;
/** 收卡之后（卡片已静止、心跳停写）降频到 3s 一拍，只为探「又开始播了没」，省电 */
const SLOW_TICK_MS: number = 3000;
/** 播放中进度只为了给卡片画进度条：落盘快照没必要每秒写，5s 一次足够 */
const STATE_WRITE_MS: number = 5000;
/** formId → dimension 这份表由卡片进程写，本进程读缓存 30s 刷新一次即可，不必每秒读文件 */
const FORMS_TTL_MS: number = 30000;
/**
 * 暂停多久之后「收卡」：停止写心跳、清掉封面 fd、把卡片收敛成静止态。
 * 卡片靠心跳判活（12s 窗口），心跳一停，卡片十几秒后就把自己当「App 不在」：
 * 播控点击改走带参拉起 App，也不再每秒等我们推数据 —— 用户暂停去干别的，
 * 桌面这张卡就不该一直在后台拉着我们每秒跑一圈。
 */
const PAUSE_COLLAPSE_MS: number = 120000;
const DEFAULT_TINT_TOP: string = '#3D3D3F';
const DEFAULT_TINT_BOT: string = '#343436';

/** 卡片需要的宿主侧实时数据（由播放通道实现，桥自己不做播放）。 */
export abstract class MeluneCardHost {
  abstract isPlaying(): boolean;
  abstract play(): void;
  abstract pause(): void;
  abstract next(): void;
  abstract previous(): void;
  abstract favorite(): void;
  abstract openNowPlaying(): void;
  abstract title(): string;
  abstract artist(): string;
  abstract coverUrl(): string;
  abstract durationMs(): number;
  abstract positionMs(): number;
  abstract lyric(): string;
  abstract isFavorite(): boolean;
  /** 播放器里是否真的挂着一路音源（冷启动时是 false，此时原生 play() 只是空转） */
  abstract canPlay(): boolean;
  /** 播放器空载时请 Dart 续播上次会话（Dart 侧 togglePlay 里有冷启续播分支） */
  abstract requestTogglePlay(): void;
  /**
   * 暂停期间把长时任务挂住 / 放掉。
   * 暂停后系统会冻结进程，进程内定时器全停，收卡的 2 分钟计时必须靠长时任务撑着才走得完。
   */
  abstract holdCardAlive(on: boolean): void;
}

interface CardSnapshot {
  title: string;
  artist: string;
  lyric: string;
  coverTag: string;
  playing: boolean;
  positionMs: number;
  durationMs: number;
  favorite: boolean;
}

function hashOf(input: string): string {
  let h: number = 0x811c9dc5;
  for (let i = 0; i < input.length; i++) {
    h = h ^ input.charCodeAt(i);
    h = (h + ((h << 1) + (h << 4) + (h << 7) + (h << 8) + (h << 24))) >>> 0;
  }
  return h.toString(16);
}

/**
 * 桌面卡片桥：把 Flutter 侧的播放态落到 filesDir 的共享快照，再推给卡片。
 *
 * 与卡片扩展进程的契约（两边的文件名 / 字段名必须一字不差）：
 *   melune_v3_card_state.json  标题/艺人/歌词/封面指纹/播放态/位置/时长/收藏
 *   melune_v3_card_cover.img   卡片封面（卡片进程重开 fd 给 formImages 用）
 *   melune_v3_card_cover.stamp 这张封面属于哪一首（= 封面指纹）
 *   melune_v3_app_heartbeat    毫秒时间戳，卡片据此判断 App 是否还活着
 *   melune_v3_card_ack         动作回执：毫秒时间戳 + 方法名
 *   melune_v3_card_forms.json  卡片进程写的 formId → dimension，这里只读来推送
 */
export class MeluneCardBridge {
  private ctx: common.UIAbilityContext;
  private host: MeluneCardHost;
  private ticker: number = -1;
  private subscriber: commonEventManager.CommonEventSubscriber | undefined = undefined;
  private last: CardSnapshot | undefined = undefined;
  private coverTagValue: string = '';
  private coverLoading: boolean = false;
  private coverFdValue: number = -1;
  private pendingOpenNowPlaying: boolean = false;
  /** 本轮「一直没在播」的起点（毫秒）；0 = 没在计时 */
  private pausedSince: number = 0;
  /** 已经收卡：心跳停写、卡片按静止态显示，直到重新开始播放 */
  private collapsed: boolean = false;

  /** 红心乐观态：-1 跟权威值，0/1 本地翻面（Dart 回推前不闪回，6s 超时交还） */
  private favOverride: number = -1;
  private favOverrideAt: number = 0;
  /** 上一次把快照写盘的时刻（播放中按 STATE_WRITE_MS 节流） */
  private lastStateWrite: number = 0;
  /** formId → dimension 的本地缓存 + 取缓存时刻 */
  private dimsCache: Record<string, number> = {};
  private dimsAt: number = 0;
  /** 心跳文件上一次写盘时刻：卡片判活窗口 12s，3s 写一次绰绰有余 */
  private lastHeartbeat: number = 0;
  private sentImgTag: Record<string, string> = {};

  constructor(ctx: common.UIAbilityContext, host: MeluneCardHost) {
    this.ctx = ctx;
    this.host = host;
  }

  start(): void {
    if (this.ticker !== -1) {
      return;
    }
    this.collapsed = false;
    this.pausedSince = 0;
    this.subscribeActions();
    this.tick();
    this.setTickInterval(TICK_MS);
    hilog.info(DOMAIN, TAG, 'card bridge started');
  }

  /** 换节奏：播放中/暂停宽限期 1s 一拍，收卡后 3s 一拍（只为探活） */
  private setTickInterval(ms: number): void {
    if (this.ticker !== -1) {
      clearInterval(this.ticker);
      this.ticker = -1;
    }
    this.ticker = setInterval(() => {
      this.tick();
      if (this.pendingOpenNowPlaying) {
        this.pendingOpenNowPlaying = false;
        this.host.openNowPlaying();
      }
    }, ms);
  }

  stop(): void {
    if (this.ticker !== -1) {
      clearInterval(this.ticker);
      this.ticker = -1;
    }
    this.closeCoverFd();
    const sub = this.subscriber;
    this.subscriber = undefined;
    if (sub !== undefined) {
      // 这个 SDK 的 unsubscribe 返回 void，不能挂 catch
      try {
        commonEventManager.unsubscribe(sub);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'unsubscribe failed');
      }
    }
    // 退出前把心跳清掉，卡片 12s 后自动显示为「App 不在」
    this.writeFile(HEARTBEAT_FILE, '0');
    // 顺手把快照刷成「不在播放」并当场推一次（dead=1）：否则卡片进程没被回收时，
    // 会一直挂着「暂停双竖条」，用户再点一下等于对着一个空播放器按暂停。
    this.publishIdle();
  }

  /** App 进程要走了：落盘「不在播放」的快照，并立刻推一次带 dead=1 的卡片数据。 */
  private publishIdle(): void {
    const prev: CardSnapshot | undefined = this.last;
    if (prev === undefined) {
      return;
    }
    const idle: CardSnapshot = {
      title: prev.title,
      artist: prev.artist,
      lyric: prev.lyric,
      coverTag: prev.coverTag,
      playing: false,
      positionMs: 0,
      durationMs: prev.durationMs,
      favorite: prev.favorite
    };
    this.saveState(idle);
    this.pushForms(idle, true, 1);
  }

  /** 卡片被点「正在播放」而要打开播放页时由 EntryAbility 调（冷启动 want 里带的）。 */
  requestOpenNowPlaying(): void {
    this.pendingOpenNowPlaying = true;
  }

  /** 冷启动 / 热启动时卡片带过来的按钮动作（playPause / next / prev / favorite）。 */
  handleCardAction(action: string): void {
    if (action === 'playPause') {
      this.playPause();
    } else if (action === 'next') {
      this.host.next();
      this.writeAck('next');
    } else if (action === 'prev') {
      this.host.previous();
      this.writeAck('prev');
    } else if (action === 'favorite') {
      this.cardFavorite();
    } else {
      hilog.warn(DOMAIN, TAG, 'unknown card action %{public}s', action);
    }
  }

  private playPause(): void {
    // 冷启动（App 刚被卡片拉起）时播放器里没有任何音源，原生 play() 是空转 —— 用户看到的就是
    // 「点了播放、App 也起来了，但歌没响」。这种场合交给 Dart 续播上次会话（带进度）。
    if (!this.host.canPlay()) {
      hilog.info(DOMAIN, TAG, 'card playPause with empty player -> ask dart resume');
      this.host.requestTogglePlay();
      this.writeAck('playPause');
      return;
    }
    if (this.host.isPlaying()) {
      this.host.pause();
    } else {
      this.host.play();
    }
    this.writeAck('playPause');
  }

  /**
   * 卡片点红心：先就地翻面（等 Dart 的 setFavoriteState 回推权威值前别闪回空心），
   * 并把这一帧立刻推下去；6s 内没等到真值就交还权威值，避免一直骗用户。
   */
  private cardFavorite(): void {
    this.favOverride = this.host.isFavorite() ? 0 : 1;
    this.favOverrideAt = Date.now();
    this.host.favorite();
    this.writeAck('favorite');
    const title: string = this.host.title();
    const snap: CardSnapshot = {
      title: title,
      artist: this.host.artist(),
      lyric: this.host.lyric(),
      coverTag: title.length > 0 ? this.coverTagValue : '',
      playing: this.host.isPlaying(),
      positionMs: this.host.positionMs(),
      durationMs: this.host.durationMs(),
      favorite: this.favOverride === 1
    };
    this.saveState(snap);
    this.pushForms(snap, true);
  }

  /** 卡片动作发生在 Dart 还没订阅事件通道时：把意向落盘，App 起来后由 Dart 取走补执行 */
  recordPendingAction(action: string): void {
    let lines: string[] = [];
    const raw: string = this.readFile(PENDING_FILE);
    if (raw.length > 0) {
      lines = raw.split('\n').map((s: string) => s.trim()).filter((s: string) => s.length > 0);
    }
    if (lines.length >= 8) {
      return;
    }
    // 播放/暂停是「意向」而不是「计数」：卡片进程和卡片 Ability 可能各写一次，
    // 连续两条 togglePlay 补执行起来就是「播一下又暂停」，看着像没反应。
    if (action === 'togglePlay' && lines.length > 0 && lines[lines.length - 1] === 'togglePlay') {
      return;
    }
    lines.push(action);
    this.writeFile(PENDING_FILE, lines.join('\n'));
    hilog.info(DOMAIN, TAG, 'card action deferred %{public}s', action);
  }

  /** Dart 起来后取走待补执行的卡片动作（取完即清） */
  takePendingActions(): string[] {
    const raw: string = this.readFile(PENDING_FILE);
    if (raw.length === 0) {
      return [];
    }
    this.writeFile(PENDING_FILE, '');
    return raw.split('\n').map((s: string) => s.trim()).filter((s: string) => s.length > 0);
  }
  /** Dart 把真实收藏态交回来了（setFavoriteState）：乐观态交还权威值并刷新卡面 */
  onFavoriteSynced(): void {
    if (this.favOverride < 0) {
      return;
    }
    this.favOverride = -1;
    this.favOverrideAt = 0;
    const title: string = this.host.title();
    const snap: CardSnapshot = {
      title: title,
      artist: this.host.artist(),
      lyric: this.host.lyric(),
      coverTag: title.length > 0 ? this.coverTagValue : '',
      playing: this.host.isPlaying(),
      positionMs: this.host.positionMs(),
      durationMs: this.host.durationMs(),
      favorite: this.host.isFavorite()
    };
    this.saveState(snap);
    this.pushForms(snap, true);
  }
  private subscribeActions(): void {
    if (this.subscriber !== undefined) {
      return;
    }
    try {
      const info: commonEventManager.CommonEventSubscribeInfo = {
        events: [ACTION_PLAY_PAUSE, ACTION_NEXT, ACTION_PREV, ACTION_FAVORITE]
      };
      const sub = commonEventManager.createSubscriberSync(info);
      commonEventManager.subscribe(sub, (err: BusinessError, data: commonEventManager.CommonEventData) => {
        if (err) {
          hilog.warn(DOMAIN, TAG, 'commonEvent error code=%{public}d', err.code);
          return;
        }
        const event: string = data.event;
        hilog.info(DOMAIN, TAG, 'card event %{public}s', event);
        if (event === ACTION_PLAY_PAUSE) {
          this.playPause();
        } else if (event === ACTION_NEXT) {
          this.host.next();
          this.writeAck('next');
        } else if (event === ACTION_PREV) {
          this.host.previous();
          this.writeAck('prev');
        } else if (event === ACTION_FAVORITE) {
          this.cardFavorite();
        }
      });
      this.subscriber = sub;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'subscribe card actions failed');
    }
  }

  // ---- 每秒一拍：读宿主实时态 → 落盘 → 推卡片 ----

  private tick(): void {
    const playingNow: boolean = this.host.isPlaying();
    // 收卡之后、音乐还没响：这一拍什么都不做（不写心跳、不拉封面、不推卡片），
    // 只留一个「是不是又开始播了」的探针，恢复播放立刻解除收卡。
    if (this.collapsed) {
      if (!playingNow) {
        return;
      }
      this.collapsed = false;
      this.pausedSince = 0;
      this.setTickInterval(TICK_MS);
      hilog.info(DOMAIN, TAG, 'card un-collapse: playback resumed');
    } else if (playingNow) {
      this.releaseHold();
      this.pausedSince = 0;
    } else {
      if (this.pausedSince === 0) {
        this.pausedSince = Date.now();
        // 暂停刚发生：把长时任务续上，别让系统把进程冻住（冻住就没人能跑完 2 分钟计时）
        this.acquireHold();
      } else if (Date.now() - this.pausedSince >= PAUSE_COLLAPSE_MS) {
        this.collapseIdle();
        return;
      }
    }
    const coverUrl: string = this.host.coverUrl();
    const title: string = this.host.title();
    if (coverUrl.length > 0) {
      this.ensureCover(coverUrl);
    }
    const now: number = Date.now();
    if (this.favOverride >= 0 && now - this.favOverrideAt > 6000) {
      this.favOverride = -1;
    }
    const snap: CardSnapshot = {
      title: title,
      artist: this.host.artist(),
      lyric: this.host.lyric(),
      coverTag: title.length > 0 ? this.coverTagValue : '',
      playing: this.host.isPlaying(),
      positionMs: this.host.positionMs(),
      durationMs: this.host.durationMs(),
      favorite: this.favOverride >= 0 ? this.favOverride === 1 : this.host.isFavorite()
    };
    if (now - this.lastHeartbeat >= 3000) {
      this.lastHeartbeat = now;
      this.writeFile(HEARTBEAT_FILE, `${now}`);
    }
    const changed: boolean = this.saveState(snap);
    this.pushForms(snap, changed);

  }

  /**
   * 暂停满 2 分钟：把卡片收敛成静止态并停写心跳。
   * 顺序有讲究 —— 先推最后一帧（还带 hb，卡片当场把进度归零、图标变 ▶），
   * 再把心跳文件写成 0、关掉封面 fd；等卡片的 12s 判活窗口过去，
   * 它自己就认为 App 不在，点击改走带参拉起，不再每秒等我们推送。
   */
  /** 暂停宽限期：持有长时任务，进程不会被冻，tick 才能走到 2 分钟 */
  private holding: boolean = false;

  private acquireHold(): void {
    if (this.holding) {
      return;
    }
    this.holding = true;
    this.host.holdCardAlive(true);
  }

  private releaseHold(): void {
    if (!this.holding) {
      return;
    }
    this.holding = false;
    this.host.holdCardAlive(false);
  }

  private collapseIdle(): void {
    this.collapsed = true;
    const prev: CardSnapshot | undefined = this.last;
    const idle: CardSnapshot = prev === undefined
      ? {
        title: '', artist: '', lyric: '', coverTag: '', playing: false,
        positionMs: 0, durationMs: 0, favorite: false
      }
      : {
        title: prev.title, artist: prev.artist, lyric: prev.lyric, coverTag: prev.coverTag,
        playing: false, positionMs: 0, durationMs: prev.durationMs, favorite: prev.favorite
      };
    this.saveState(idle);
    this.pushForms(idle, true, 0);
    this.writeFile(HEARTBEAT_FILE, '0');
    this.closeCoverFd();
    hilog.info(DOMAIN, TAG, 'card collapsed after %{public}dms idle', PAUSE_COLLAPSE_MS);
    // 收卡后降频：只剩探活（又开始播了就解除收卡），不必每秒跑一圈
    this.setTickInterval(SLOW_TICK_MS);
    // 放长时任务必须放在最后：一放掉系统就会冻进程，前面那次 updateForm 可能还没送出去
    this.releaseHold();
  }

  private sameAs(newSnap: CardSnapshot, oldSnap: CardSnapshot | undefined): boolean {
    if (oldSnap === undefined) {
      return false;
    }
    return newSnap.title === oldSnap.title && newSnap.artist === oldSnap.artist
      && newSnap.lyric === oldSnap.lyric && newSnap.coverTag === oldSnap.coverTag
      && newSnap.playing === oldSnap.playing && newSnap.favorite === oldSnap.favorite
      && Math.abs(newSnap.positionMs - oldSnap.positionMs) < 200
      && newSnap.durationMs === oldSnap.durationMs;
  }

  private saveState(snap: CardSnapshot): boolean {
    const changed: boolean = !this.sameAs(snap, this.last);
    this.last = snap;
    const now: number = Date.now();
    // 播放中位置每秒都在变，但「写盘快照」只是给卡片进程首帧用的，5s 一次足够；
    // 暂停/内容变化必须立刻写（退出、收卡都靠它）。
    if (!changed && snap.playing && now - this.lastStateWrite < STATE_WRITE_MS) {
      return changed;
    }
    if (!changed && !snap.playing) {
      return changed;
    }
    this.lastStateWrite = now;
    const state: Record<string, Object> = {};
    state['title'] = snap.title;
    state['artist'] = snap.artist;
    state['lyric'] = snap.lyric;
    state['cover'] = snap.coverTag.length > 0 ? `${this.ctx.filesDir}/${COVER_FILE}` : '';
    state['playing'] = snap.playing;
    state['positionMs'] = snap.positionMs;
    state['durationMs'] = snap.durationMs;
    state['tintTop'] = DEFAULT_TINT_TOP;
    state['tintBot'] = DEFAULT_TINT_BOT;
    state['coverTag'] = snap.coverTag;
    state['favorite'] = snap.favorite;
    this.writeFile(STATE_FILE, JSON.stringify(state));
    return changed;
  }

  private pushForms(snap: CardSnapshot, changed: boolean, deadFlag: number = 0): void {
    const dimensionMap: Record<string, number> = this.readFormDimensions();
    if (Object.keys(dimensionMap).length === 0) {
      return;
    }
    // 播放中每秒跟一次进度；静止时只在内容变化时推，别空转
    if (!changed && !snap.playing) {
      return;
    }
    const duration: number = snap.durationMs > 0 ? snap.durationMs : 1;
    const progress: number = Math.max(0, Math.min(100,
      Math.round((snap.positionMs / duration) * 100)));
    const ids: string[] = Object.keys(dimensionMap);

    for (const id of ids) {
      const data: Record<string, Object> = {};
      data['dimension'] = dimensionMap[id];
      data['title'] = snap.title;
      data['artist'] = snap.artist;
      data['lyric'] = snap.lyric;
      data['playing'] = snap.playing;
      data['progress'] = progress;
      data['tintTop'] = DEFAULT_TINT_TOP;
      data['tintBot'] = DEFAULT_TINT_BOT;
      data['timeText'] = `${this.clock(snap.positionMs)} / ${this.clock(snap.durationMs)}`;
      // 时间也走数字字段：字符串型 payload 在真机表单里只在长度变化时才刷新，
      // 「0:00 / 3:16」→「0:41 / 3:16」长度一样，卡上就一直停在 0:00。数字不会。
      data['curMs'] = snap.positionMs;
      data['durMs'] = snap.durationMs;

      data['hb'] = Date.now();
      data['dead'] = deadFlag;
      data['fav'] = snap.title.length > 0 && snap.favorite ? 1 : 0;
      const fd: number = this.coverFd(snap.coverTag);
      // 封面只在换歌那一拍下发：每拍都带 formImages 会让表单渲染器把这帧当图片刷新，
      // 后续 text/进度的 updateForm 全被丢掉（卡面会锁死在起播那一帧）。
      const imgKey: string = id;
      if (fd >= 0 && this.sentImgTag[imgKey] !== snap.coverTag) {
        const imageName: string = `coverAlive${snap.coverTag}`;
        const images: Record<string, number> = {};
        images[imageName] = fd;
        data['formImages'] = images;
        data['cover'] = `memory://${imageName}`;
        this.sentImgTag[imgKey] = snap.coverTag;
      } else if (fd < 0 && this.sentImgTag[imgKey] !== '') {
        data['cover'] = '';
        this.sentImgTag[imgKey] = '';
      }
      const binding = formBindingData.createFormBindingData(data);
      formProvider.updateForm(id, binding).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'updateForm %{public}s failed code=%{public}d', id, error.code);
      });
    }
  }

  private readFormDimensions(): Record<string, number> {
    const now: number = Date.now();
    if (this.dimsAt !== 0 && now - this.dimsAt < FORMS_TTL_MS) {
      return this.dimsCache;
    }
    const raw: string = this.readFile(FORMS_FILE);
    if (raw.length === 0) {
      // 卡片进程还没写过表（刚加卡）：留 8s 后重读即可，别每拍都去碰文件
      this.dimsCache = {};
      this.dimsAt = now - FORMS_TTL_MS + 8000;
      return this.dimsCache;
    }
    try {
      this.dimsCache = JSON.parse(raw) as Record<string, number>;
      this.dimsAt = now;
      return this.dimsCache;
    } catch (error) {
      return this.dimsCache;
    }
  }

  private clock(ms: number): string {
    if (ms <= 0) {
      return '0:00';
    }
    const total: number = Math.floor(ms / 1000);
    const m: number = Math.floor(total / 60);
    const s: number = total % 60;
    const tail: string = s < 10 ? `0${s}` : `${s}`;
    return `${m}:${tail}`;
  }

  // ---- 封面：跨进程只能给文件，卡片进程再自己开 fd ----

  private ensureCover(url: string): void {
    const tag: string = hashOf(url);
    if (tag === this.coverTagValue) {
      return;
    }
    if (this.coverLoading) {
      return;
    }
    this.coverLoading = true;
    this.fetchCover(url, tag)
      .then(() => {
        this.coverLoading = false;
      })
      .catch(() => {
        this.coverLoading = false;
      });
  }

  private async fetchCover(url: string, tag: string): Promise<void> {
    const path: string = `${this.ctx.filesDir}/${COVER_FILE}`;
    if (url.startsWith('file://') || url.startsWith('/')) {
      const from: string = url.startsWith('file://') ? url.substring(7) : url;
      try {
        fileIo.copyFileSync(from, path);
        this.commitCover(tag);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'copy local cover failed');
      }
      return;
    }
    if (!url.startsWith('http')) {
      return;
    }
    const request = http.createHttp();
    try {
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 8000,
        readTimeout: 8000,
        usingCache: false
      });
      if (response.responseCode !== 200) {
        throw new Error(`http ${response.responseCode}`);
      }
      const raw: Object = response.result as Object;
      if (!(raw instanceof ArrayBuffer)) {
        throw new Error('not binary');
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, raw as ArrayBuffer);
      fileIo.closeSync(file);
      this.commitCover(tag);
      hilog.info(DOMAIN, TAG, 'cover saved tag=%{public}s', tag);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'fetch cover failed');
    } finally {
      request.destroy();
    }
  }

  private commitCover(tag: string): void {
    this.coverTagValue = tag;
    this.writeFile(COVER_STAMP_FILE, tag);
    // 封面换了，旧 fd 指向的仍是旧内容，必须重开
    this.closeCoverFd();
  }

  private coverFd(tag: string): number {
    if (tag.length === 0) {
      return -1;
    }
    const stamp: string = this.readFile(COVER_STAMP_FILE).trim();
    if (stamp !== tag) {
      return -1;
    }
    if (this.coverFdValue >= 0) {
      return this.coverFdValue;
    }
    try {
      const path: string = `${this.ctx.filesDir}/${COVER_FILE}`;
      if (!fileIo.accessSync(path)) {
        return -1;
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      this.coverFdValue = file.fd;
      return this.coverFdValue;
    } catch (error) {
      return -1;
    }
  }

  private closeCoverFd(): void {
    if (this.coverFdValue < 0) {
      return;
    }
    try {
      fileIo.closeSync(this.coverFdValue);
    } catch (error) {
      // 忽略
    }
    this.coverFdValue = -1;
  }

  // ---- 文件 ----

  private writeAck(method: string): void {
    this.writeFile(ACK_FILE, `${Date.now()} ${method}`);
  }

  private readFile(name: string): string {
    const path: string = `${this.ctx.filesDir}/${name}`;
    try {
      if (!fileIo.accessSync(path)) {
        return '';
      }
      return fileIo.readTextSync(path);
    } catch (error) {
      return '';
    }
  }

  private writeFile(name: string, content: string): void {
    const path: string = `${this.ctx.filesDir}/${name}`;
    const tmpPath: string = `${path}.tmp`;
    // 先写临时文件再改名：进程被系统杀掉/崩溃时不会留下 0 字节的半截文件。
    // 状态文件被截断过一次，卡片就读成空态（未在播放、歌词消失、封面没了）。
    try {
      const file = fileIo.openSync(tmpPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, content);
      fileIo.closeSync(file);
      fileIo.renameSync(tmpPath, path);
      return;
    } catch (error) {
      // 改名失败就退回直接覆盖，宁可冒截断风险也别让卡片拿不到数据
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'atomic write %{public}s failed: %{public}s', name, err.message);
    }
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, content);
      fileIo.closeSync(file);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'write %{public}s failed: %{public}s', name, err.message);
    }
  }
}
