import { formBindingData, FormExtensionAbility, formProvider, formInfo } from '@kit.FormKit';
import { commonEventManager, BusinessError } from '@kit.BasicServicesKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneCard';

const ACTION_PLAY_PAUSE: string = 'com.melune.player.action.PLAY_PAUSE';
const ACTION_NEXT: string = 'com.melune.player.action.NEXT';
const ACTION_PREV: string = 'com.melune.player.action.PREV';
const ACTION_FAVORITE: string = 'com.melune.player.action.FAVORITE';

const STATE_FILE: string = 'melune_card_state.json';
const FORMS_FILE: string = 'melune_card_forms.json';
const COVER_FILE: string = 'melune_card_cover.img';
/** 主应用写的「缓存里这张封面是哪一首」的戳记（内容 = 封面指纹） */
const COVER_STAMP_FILE: string = 'melune_card_cover.stamp';
/** 主应用的心跳：播放中每 2s、暂停时降到 8s 一次；窗口取 12s 覆盖两种节拍 */
const HEARTBEAT_FILE: string = 'melune_app_heartbeat';
const ALIVE_WINDOW_MS: number = 12000;
/** 主应用 native 侧执行完播放动作后写的回执（内容 = 毫秒时间戳 + 方法名） */
const ACK_FILE: string = 'melune_card_ack';
/** 点击后等多久没见到回执就判定「App 在但没执行」，改走带参拉起 */
const ACK_WAIT_MS: number = 1600;
/** 诊断：卡片点击 / 应用侧执行 的累积日志 */
const DIAG_FILE: string = 'melune_card_clicks.txt';

interface CardEventParams {
  source: string;
}

/** 主应用写、卡片读的播放态快照 */
interface CardState {
  title: string;
  artist: string;
  lyric: string;
  cover: string;
  playing: boolean;
  positionMs: number;
  durationMs: number;
  /** 封面取色算出的卡面渐变（主应用取好色一起落盘，卡片死了也能重推同一个颜色） */
  tintTop?: string;
  tintBot?: string;
  /** 曲目序号：落盘快照是哪一首的 */
  seq?: number;
  /**
   * 缓存封面文件的指纹（与 melune_card_cover.stamp 内容比对）。
   * 封面文件是「一个固定路径反复覆写」的，卡片进程只能读到当前那张图；
   * 对不上说明图片已经换了一首而文字快照还是旧的 —— 那就不要给图，避免张冠李戴。
   */
  coverTag?: string;
  /** 当前曲目是否已收藏（App 内「我喜欢」的真实状态，卡片红心靠它点亮） */
  favorite?: boolean;
}

function emptyState(): CardState {
  const state: CardState = {
    title: '弥音',
    artist: '还没有在播放',
    lyric: '打开弥音挑一首歌',
    cover: '',
    playing: false,
    positionMs: 0,
    durationMs: 0,
    tintTop: undefined,
    tintBot: undefined
  };
  return state;
}

/**
 * 弥音桌面卡片（1*2 / 2*2 / 2*4 / 4*4 共用一张，按 dimension 换布局）。
 *
 * 数据通道：
 *  主应用 → 卡片：主应用把播放态写进 filesDir/melune_card_state.json，
 *                再用 formProvider.updateForm() 推给每一张已添加的卡片。
 *  卡片 → 主应用：按钮走 postCardAction(message)，这里发公共事件，
 *                主应用里已订阅的那套（LiveActivity）会翻成 mediaCommand 交给播放器。
 */
export default class MeluneCardAbility extends FormExtensionAbility {
  private aliveTimer: number = -1;
  private lastAlive: boolean = true;
  private coverFdValue: number = -1;
  /** 当前常驻 fd 里那张封面的指纹（换歌就重开，避免把旧 inode 的图继续挂上去） */
  private coverTagValue: string = '';

  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId: string = this.formIdOf(want);
    const dimension: number = this.dimensionOf(want);
    hilog.info(DOMAIN, TAG, 'onAddForm id=%{public}s dim=%{public}d', formId, dimension);
    this.rememberForm(formId, dimension);
    this.startAliveWatch();
    return formBindingData.createFormBindingData(this.payload(dimension));
  }

  /**
   * 盯住主应用的生死：App 被杀掉后没人再推数据，卡片上的「暂停」双竖条会一直挂着。
   * 这里在卡片进程里每 3s 看一眼心跳，一旦从「在」变成「不在」，立刻把 payload 重推一遍
   * （payload 里 playing 已经按 alive 收敛成 false，dead 置 1）。
   * 卡片 UI 里不能用 setTimeout，但 FormExtensionAbility 进程里可以。
   */
  private startAliveWatch(): void {
    if (this.aliveTimer !== -1) {
      return;
    }
    this.lastAlive = this.appAlive();
    this.aliveTimer = setInterval(() => {
      const alive: boolean = this.appAlive();
      if (alive === this.lastAlive) {
        return;
      }
      this.lastAlive = alive;
      this.appendClickLog(`app alive -> ${alive}`);
      // 只在「App 没了」时用磁盘快照兜底重推。
      // App 活着的时候卡片由主应用按内存最新快照实时推，这里再拿落盘快照推一遍
      // 就等于把可能落后一首的旧数据盖到卡片上（这张卡「跳回上一首」的另一条路径）。
      if (!alive) {
        this.refreshAllForms();
      }
    }, 3000);
  }

  /** 把所有已添加的卡片按当前快照重推一遍 */
  private refreshAllForms(): void {
    const forms: Record<string, number> = this.readForms();
    const keys: string[] = Object.keys(forms);
    for (const key of keys) {
      formProvider.updateForm(key, formBindingData.createFormBindingData(this.payload(forms[key])))
        .catch(() => undefined);
    }
  }

  onUpdateForm(formId: string): void {
    const dimension: number = this.formDimension(formId);
    this.startAliveWatch();
    // 系统/自愈定时刷新：App 还在跑的时候，卡片上的数据以主应用实时推送为准。
    // 这里再按落盘快照推一次，会把「上一首」的旧文字盖回卡片（用户看到的「跳回旧歌」）。
    if (this.appAlive()) {
      return;
    }
    formProvider.updateForm(formId, formBindingData.createFormBindingData(this.payload(dimension)))
      .catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'updateForm failed code=%{public}d %{public}s', error.code, error.message);
      });
  }

  onFormEvent(formId: string, message: string): void {
    let method: string = '';
    try {
      const parsed = JSON.parse(message) as Record<string, Object>;
      const raw: Object | undefined = parsed['method'];
      method = raw === undefined ? '' : String(raw);
    } catch (error) {
      method = '';
    }
    hilog.info(DOMAIN, TAG, 'onFormEvent %{public}s', method);
    let action: string = '';
    if (method === 'playPause') {
      action = ACTION_PLAY_PAUSE;
    } else if (method === 'next') {
      action = ACTION_NEXT;
    } else if (method === 'prev') {
      action = ACTION_PREV;
    } else if (method === 'favorite') {
      action = ACTION_FAVORITE;
    } else {
      return;
    }
    // 只有播控三键会写 native 回执（EchoPlayerHandler.ackCard），收藏没有回执，
    // 所以「等回执再升级拉起」这一道对收藏直接跳过，免得白等 1.6s。
    const needsAck: boolean = method !== 'favorite';
    // 先把事件发出去：后面读心跳、写诊断日志都是磁盘 I/O，
    // 放在 publish 之前会直接加在「按下 → 播放器有反应」的链路上。
    const params: CardEventParams = { source: 'card' };
    const options: commonEventManager.CommonEventPublishData = {
      parameters: params
    };
    const sentAt: number = Date.now();
    commonEventManager.publish(action, options, (err: BusinessError) => {
      if (err) {
        hilog.warn(DOMAIN, TAG, 'publish failed code=%{public}d %{public}s', err.code, err.message);
      }
    });
    // 判活 / 写诊断日志都是同步磁盘 I/O，扔到下一个 tick，
    // 别让它们堵在「按下 → App 收到公共事件」这条链路上（实测能省掉一两百毫秒）。
    setTimeout(() => {
      const alive: boolean = this.appAlive();
      this.startAliveWatch();
      this.appendClickLog(`card message ${method} alive=${alive} hbRaw=${this.readFile(HEARTBEAT_FILE)}`);
      if (!alive) {
        // App 没在跑（或已被冻结）：公共事件没人收，正式执行要靠下面这张回推把点击补成 router 拉起。
        // 这里不能自己拉起 App —— FormExtensionContext 没有 startAbility，
        // WantAgent.trigger(START_ABILITY) 实测被系统挡掉（caller unfocused / PERMISSION_DENIED）。
        hilog.info(DOMAIN, TAG, 'app not alive, push dead=1 for %{public}s', method);
        formProvider.updateForm(formId,
          formBindingData.createFormBindingData(this.payload(this.formDimension(formId))))
          .catch(() => undefined);
      }
    }, 0);
    // 第二道检查：App 进程还活着（心跳新鲜），但 Web 已经被系统冻结、没执行这次的播放动作。
    // 这时公共事件等于石沉大海，用户看到的就是「卡片按钮点了没反应」。
    // 等一个回执窗口，仍没有 native 回执就带 dead=1 回推，卡片那边会把它补成带参拉起 App。
    setTimeout(() => {
      if (!needsAck) {
        return;
      }
      if (!this.appAlive()) {
        return; // 上面那条已经处理过了
      }
      const ackAt: number = this.cardAckTs();
      if (ackAt >= sentAt) {
        return; // native 已经执行，正常
      }
      hilog.info(DOMAIN, TAG, 'no ack for %{public}s, escalate to router', method);
      this.appendClickLog(`no ack ${method} ackAt=${ackAt} sentAt=${sentAt}`);
      formProvider.updateForm(formId,
        formBindingData.createFormBindingData(this.payload(this.formDimension(formId), true)))
        .catch(() => undefined);
    }, ACK_WAIT_MS);
  }

  /** 最近一次 native 播放动作回执的时间戳；没有回执返回 0 */
  private cardAckTs(): number {
    const raw: string = this.readFile(ACK_FILE).trim();
    if (raw.length === 0) {
      return 0;
    }
    const at: number = raw.indexOf(' ');
    const head: string = at > 0 ? raw.substring(0, at) : raw;
    const ts: number = Number(head);
    return Number.isFinite(ts) && ts > 0 ? ts : 0;
  }

  onRemoveForm(formId: string): void {
    hilog.info(DOMAIN, TAG, 'onRemoveForm id=%{public}s', formId);
    const forms: Record<string, number> = this.readForms();
    const next: Record<string, number> = {};
    const keys: string[] = Object.keys(forms);
    for (const key of keys) {
      if (key !== formId) {
        next[key] = forms[key];
      }
    }
    this.writeFile(FORMS_FILE, JSON.stringify(next));
  }

  // ---- 数据拼装 ----

  /** 主应用心跳是否新鲜（= App 进程在、公共事件有人收） */
  private appAlive(): boolean {
    const raw: string = this.readFile(HEARTBEAT_FILE);
    if (raw.length === 0) {
      return false;
    }
    const ts: number = Number(raw);
    if (!Number.isFinite(ts) || ts <= 0) {
      return false;
    }
    return Date.now() - ts < ALIVE_WINDOW_MS;
  }

  /** 带参拉起主应用：由卡片 UI 的 postCardAction(router) 完成，这里不再实现 */

  private payload(dimension: number, forceDead: boolean = false): Record<string, Object> {
    const state: CardState = this.readState();
    const alive: boolean = this.appAlive();
    const duration: number = state.durationMs > 0 ? state.durationMs : 1;
    const progress: number = Math.max(0, Math.min(100,
      Math.round((state.positionMs / duration) * 100)));
    const data: Record<string, Object> = {};
    data['dimension'] = dimension;
    data['title'] = state.title;
    data['artist'] = state.artist;
    data['lyric'] = state.lyric;
    // 封面：主应用推下来的是 memory:// 临时图，跨进程/跨次刷新会失效，
    // 这里改用自己的缓存文件重开 fd（App 被杀后卡片也能继续显示封面）。
    // 但只有「文件戳记的指纹 == STATE_FILE 里的 coverTag」才认这张图：
    // 缓存文件是一个固定路径反复覆写的，若图片已经换成下一首而文字还是旧的，
    // 就会拼出「新封面 + 上一首歌名」——宁可这次不给图，也不能张冠李戴。
    const tag: string = state.coverTag === undefined ? '' : state.coverTag;
    const stamp: string = tag.length > 0 ? this.readFile(COVER_STAMP_FILE).trim() : '';
    const fd: number = tag.length > 0 && stamp === tag ? this.coverFd(tag) : -1;
    if (fd >= 0) {
      // 图片名带上指纹：同一张卡换歌要换名字，渲染进程才会真的换图
      const imageName: string = `coverAlive${tag}`;
      const images: Record<string, number> = {};
      images[imageName] = fd;
      data['formImages'] = images;
      data['cover'] = `memory://${imageName}`;
    } else {
      data['cover'] = '';
    }
    // App 已经不在跑了：播放器也没了，卡片不能还挂着「暂停」双竖条（用户反馈的问题）
    data['playing'] = state.playing && alive;
    data['progress'] = progress;
    // 卡面底色（封面取色结果，主应用取好一起落盘）
    data['tintTop'] = state.tintTop !== undefined && state.tintTop.length > 0 ? state.tintTop : '#3D3D3F';
    data['tintBot'] = state.tintBot !== undefined && state.tintBot.length > 0 ? state.tintBot : '#343436';
    data['timeText'] = `${this.clock(state.positionMs)} / ${this.clock(state.durationMs)}`;
    // 心跳时间戳给卡片 UI 判活用：点击那一刻比一下就知道该发公共事件还是拉起 App
    data['hb'] = this.heartbeatTs();
    // 卡片 UI 的补触发信号：1 = 这次点击没人执行（App 不在，或 App 在但 Web 被冻结），
    // 卡片看到它就把刚才那次点击补成 router 带参拉起
    data['dead'] = forceDead ? 1 : (alive ? 0 : 1);
    // 收藏态：1 = 已收藏（卡片上红心实心），0 = 未收藏
    // 落盘快照里的 favorite 是上一首留下的；没有曲目（未在播放）时必须压成 0，
    // 否则卡片会出现「未在播放 + 红心实心」（用户反馈）。
    const hasTrackForFav: boolean = state.title.length > 0;
    data['fav'] = hasTrackForFav && state.favorite === true ? 1 : 0;
    return data;
  }

  /** 主应用缓存的封面（cacheDir/melune_card_cover.img）→ 常驻 fd，供 formImages 取图 */
  private coverFd(tag: string): number {
    // 同一张图才复用 fd；指纹变了说明换歌了，重新开一次（万一主应用是整文件替换而不是覆写）
    if (this.coverFdValue >= 0 && this.coverTagValue === tag) {
      return this.coverFdValue;
    }
    this.closeCoverFd();
    const path: string = `${this.context.cacheDir}/${COVER_FILE}`;
    try {
      if (!fileIo.accessSync(path)) {
        return -1;
      }
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      this.coverFdValue = file.fd;
      this.coverTagValue = tag;
      return this.coverFdValue;
    } catch (error) {
      this.coverFdValue = -1;
      this.coverTagValue = '';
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
    this.coverTagValue = '';
  }

  private heartbeatTs(): number {    const raw: string = this.readFile(HEARTBEAT_FILE);
    if (raw.length === 0) {
      return 0;
    }
    const ts: number = Number(raw);
    return Number.isFinite(ts) && ts > 0 ? ts : 0;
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

  private formIdOf(want: Want): string {
    const params: Record<string, Object> = want.parameters === undefined ? {} : want.parameters;
    const raw: Object | undefined = params[formInfo.FormParam.IDENTITY_KEY];
    return raw === undefined ? '' : String(raw);
  }

  private dimensionOf(want: Want): number {
    const params: Record<string, Object> = want.parameters === undefined ? {} : want.parameters;
    const raw: Object | undefined = params[formInfo.FormParam.DIMENSION_KEY];
    if (raw === undefined) {
      return 2;
    }
    return Number(raw);
  }

  // ---- 跨进程文件读写 ----

  private readState(): CardState {
    const raw: string = this.readFile(STATE_FILE);
    if (raw.length === 0) {
      return emptyState();
    }
    try {
      const parsed = JSON.parse(raw) as CardState;
      const state: CardState = {
        title: parsed.title === undefined ? '' : parsed.title,
        artist: parsed.artist === undefined ? '' : parsed.artist,
        lyric: parsed.lyric === undefined ? '' : parsed.lyric,
        cover: parsed.cover === undefined ? '' : parsed.cover,
        playing: parsed.playing === true,
        positionMs: parsed.positionMs === undefined ? 0 : parsed.positionMs,
        durationMs: parsed.durationMs === undefined ? 0 : parsed.durationMs,
        tintTop: parsed.tintTop === undefined ? '' : parsed.tintTop,
        tintBot: parsed.tintBot === undefined ? '' : parsed.tintBot,
        seq: parsed.seq === undefined ? 0 : parsed.seq,
        coverTag: parsed.coverTag === undefined ? '' : parsed.coverTag,
        favorite: parsed.favorite === true
      };
      return state;
    } catch (error) {
      return emptyState();
    }
  }

  private readForms(): Record<string, number> {
    const raw: string = this.readFile(FORMS_FILE);
    if (raw.length === 0) {
      return {};
    }
    try {
      return JSON.parse(raw) as Record<string, number>;
    } catch (error) {
      return {};
    }
  }

  private rememberForm(formId: string, dimension: number): void {
    if (formId.length === 0) {
      return;
    }
    const forms: Record<string, number> = this.readForms();
    forms[formId] = dimension;
    this.writeFile(FORMS_FILE, JSON.stringify(forms));
  }

  private formDimension(formId: string): number {
    const forms: Record<string, number> = this.readForms();
    const dimension: number | undefined = forms[formId];
    return dimension === undefined ? 2 : dimension;
  }

  private readFile(name: string): string {
    const dir: string = this.context.filesDir;
    const path: string = `${dir}/${name}`;
    try {
      if (!fileIo.accessSync(path)) {
        return '';
      }
      return fileIo.readTextSync(path);
    } catch (error) {
      return '';
    }
  }

  /** 诊断：把卡片这一次点击和应用侧收到的情况按行累积，便于 hdc cat 直接看 */
  private appendClickLog(line: string): void {
    const dir: string = this.context.filesDir;
    const path: string = `${dir}/${DIAG_FILE}`;
    try {
      const fd = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.APPEND);
      fileIo.writeSync(fd.fd, `${Date.now()} ${line}\n`);
      fileIo.closeSync(fd);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'append diag failed: %{public}s', err.message);
    }
  }

  private writeFile(name: string, content: string): void {
    const dir: string = this.context.filesDir;
    const path: string = `${dir}/${name}`;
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
