import { formBindingData, FormExtensionAbility, formProvider, formInfo } from '@kit.FormKit';
import { commonEventManager, BusinessError } from '@kit.BasicServicesKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';

const DOMAIN: number = 0x0D00;
const TAG: string = 'MeluneCard';

const ACTION_PLAY_PAUSE: string = 'com.melune.player.action.PLAY_PAUSE';
const ACTION_NEXT: string = 'com.melune.player.action.NEXT';
const ACTION_PREV: string = 'com.melune.player.action.PREV';
const ACTION_FAVORITE: string = 'com.melune.player.action.FAVORITE';

const STATE_FILE: string = 'melune_v3_card_state.json';
const FORMS_FILE: string = 'melune_v3_card_forms.json';
const COVER_FILE: string = 'melune_v3_card_cover.img';
/** 主应用写的「缓存里这张封面是哪一首」的戳记（内容 = 封面指纹） */
const COVER_STAMP_FILE: string = 'melune_v3_card_cover.stamp';
/** 主应用心跳：播放中 2s 一次、暂停降到 8s 一次；窗口取 12s 覆盖两种节拍 */
const HEARTBEAT_FILE: string = 'melune_v3_app_heartbeat';
const ALIVE_WINDOW_MS: number = 12000;
/** 主应用执行完播放动作后写的回执（内容 = 毫秒时间戳 + 方法名） */
const ACK_FILE: string = 'melune_v3_card_ack';
const ACK_WAIT_MS: number = 1600;
const DIAG_FILE: string = 'melune_v3_card_clicks.txt';
/** 卡片动作意向落盘（App 不在时写，Dart 起来后由 takePendingCardActions 取走补执行） */
const PENDING_FILE: string = 'melune_v3_card_pending';

interface CardState {
  title: string;
  artist: string;
  lyric: string;
  cover: string;
  playing: boolean;
  positionMs: number;
  durationMs: number;
  tintTop: string;
  tintBot: string;
  coverTag: string;
  favorite: boolean;
}

function emptyState(): CardState {
  const state: CardState = {
    title: '',
    artist: '',
    lyric: '',
    cover: '',
    playing: false,
    positionMs: 0,
    durationMs: 0,
    tintTop: '#3D3D3F',
    tintBot: '#343436',
    coverTag: '',
    favorite: false
  };
  return state;
}

/**
 * 弥音 3.0 桌面卡片（1*2 / 2*2 / 2*4 / 4*4 共用一张，按 dimension 换布局）。
 *
 * 数据通道与 2.9 同一套（这套在 2.9 上踩过一整轮真机，别改）：
 *   App → 卡片：App 把播放态写进 filesDir/melune_v3_card_state.json，再用 formProvider.updateForm() 推。
 *   卡片 → App：按钮 postCardAction(message) 到这里发公共事件；App 不在时卡片自己改成 router 带参拉起。
 *   App 卡住执行不了时：等回执窗口，仍无回执就回推 dead=1，卡片把它补成带参拉起。
 */
export default class MeluneCardAbility extends FormExtensionAbility {
  private aliveTimer: number = -1;
  private lastAlive: boolean = true;
  private coverFdValue: number = -1;
  private coverTagValue: string = '';

  onAddForm(want: Want): formBindingData.FormBindingData {
    const formId: string = this.formIdOf(want);
    const dimension: number = this.dimensionOf(want);
    hilog.info(DOMAIN, TAG, 'onAddForm id=%{public}s dim=%{public}d', formId, dimension);
    this.rememberForm(formId, dimension);
    this.startAliveWatch();
    return formBindingData.createFormBindingData(this.payload(dimension));
  }

  /** 盯住 App 生死：App 被杀后没人再推数据，卡片上的「暂停」双竖条会一直挂着。 */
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
      if (!alive) {
        this.refreshAllForms();
      }
    }, 3000);
  }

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
    // App 还在跑时数据以主应用实时推送为准，这里再按落盘快照推会把上一首盖回来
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
    // 公共事件是「谁订阅谁收到」：App 刚被卡片拉起（冷启）时桥还没订阅，事件就丢了，
    // 用户看到的就是「点了播放没反应」。App 不活着时同步落一份意向，Dart 起来后补执行。
    if (!this.appAlive()) {
      const pending: string = method === 'playPause' ? 'togglePlay'
        : method === 'next' ? 'next'
          : method === 'prev' ? 'previous'
            : method === 'favorite' ? 'toggleFavorite' : '';
      this.appendPendingAction(pending);
    }
    const needsAck: boolean = method !== 'favorite';
    const params: Record<string, string> = { 'source': 'card' };
    const options: commonEventManager.CommonEventPublishData = { parameters: params };
    const sentAt: number = Date.now();
    commonEventManager.publish(action, options, (err: BusinessError) => {
      if (err) {
        hilog.warn(DOMAIN, TAG, 'publish failed code=%{public}d %{public}s', err.code, err.message);
      }
    });
    setTimeout(() => {
      const alive: boolean = this.appAlive();
      this.startAliveWatch();
      this.appendClickLog(`card message ${method} alive=${alive} hb=${this.readFile(HEARTBEAT_FILE)}`);
      if (!alive) {
        hilog.info(DOMAIN, TAG, 'app not alive, push dead=1 for %{public}s', method);
        formProvider.updateForm(formId,
          formBindingData.createFormBindingData(this.payload(this.formDimension(formId))))
          .catch(() => undefined);
      }
    }, 0);
    setTimeout(() => {
      if (!needsAck) {
        return;
      }
      if (!this.appAlive()) {
        return;
      }
      const ackAt: number = this.cardAckTs();
      if (ackAt >= sentAt) {
        return;
      }
      hilog.info(DOMAIN, TAG, 'no ack for %{public}s, escalate', method);
      this.appendClickLog(`no ack ${method} ackAt=${ackAt} sentAt=${sentAt}`);
      formProvider.updateForm(formId,
        formBindingData.createFormBindingData(this.payload(this.formDimension(formId), true)))
        .catch(() => undefined);
    }, ACK_WAIT_MS);
  }

  /** App 不在时的卡片动作落盘（与 MeluneCardBridge.recordPendingAction 同一份文件、同一格式） */
  private appendPendingAction(command: string): void {
    if (command.length === 0) {
      return;
    }
    let lines: string[] = [];
    const raw: string = this.readFile(PENDING_FILE);
    if (raw.length > 0) {
      lines = raw.split('\n').map((s: string) => s.trim()).filter((s: string) => s.length > 0);
    }
    if (lines.length >= 8) {
      return;
    }
    // 播放/暂停是意向不是计数：文件里已经排着一条就别再写，否则补执行会「播了又暂停」。
    if (command === 'togglePlay' && lines.length > 0 && lines[lines.length - 1] === 'togglePlay') {
      return;
    }
    lines.push(command);
    this.writeFile(PENDING_FILE, lines.join('\n'));
    hilog.info(DOMAIN, TAG, 'pending card action %{public}s (app not alive)', command);
  }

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
    // 封面：主应用推下来的是 memory:// 临时图，跨进程会失效，这里用缓存文件重开 fd
    const tag: string = state.coverTag;
    const stamp: string = tag.length > 0 ? this.readFile(COVER_STAMP_FILE).trim() : '';
    const fd: number = tag.length > 0 && stamp === tag ? this.coverFd(tag) : -1;
    if (fd >= 0) {
      const imageName: string = `coverAlive${tag}`;
      const images: Record<string, number> = {};
      images[imageName] = fd;
      data['formImages'] = images;
      data['cover'] = `memory://${imageName}`;
    } else {
      data['cover'] = '';
    }
    data['playing'] = state.playing && alive;
    data['progress'] = progress;
    data['tintTop'] = state.tintTop.length > 0 ? state.tintTop : '#3D3D3F';
    data['tintBot'] = state.tintBot.length > 0 ? state.tintBot : '#343436';
    data['timeText'] = `${this.clock(state.positionMs)} / ${this.clock(state.durationMs)}`;
    data['curMs'] = state.positionMs;
    data['durMs'] = state.durationMs;
    data['hb'] = this.heartbeatTs();
    data['dead'] = forceDead ? 1 : (alive ? 0 : 1);
    const hasTrackForFav: boolean = state.title.length > 0;
    data['fav'] = hasTrackForFav && state.favorite ? 1 : 0;
    return data;
  }

  private coverFd(tag: string): number {
    if (this.coverFdValue >= 0 && this.coverTagValue === tag) {
      return this.coverFdValue;
    }
    this.closeCoverFd();
    const path: string = `${this.context.filesDir}/${COVER_FILE}`;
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

  private heartbeatTs(): number {
    const raw: string = this.readFile(HEARTBEAT_FILE);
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

  // ---- 跨进程文件读写（App 与卡片进程共用一个沙箱 filesDir） ----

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
        tintTop: parsed.tintTop === undefined ? '#3D3D3F' : parsed.tintTop,
        tintBot: parsed.tintBot === undefined ? '#343436' : parsed.tintBot,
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
    const path: string = `${this.context.filesDir}/${name}`;
    try {
      if (!fileIo.accessSync(path)) {
        return '';
      }
      return fileIo.readTextSync(path);
    } catch (error) {
      return '';
    }
  }

  private appendClickLog(line: string): void {
    const path: string = `${this.context.filesDir}/${DIAG_FILE}`;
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
    const path: string = `${this.context.filesDir}/${name}`;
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
