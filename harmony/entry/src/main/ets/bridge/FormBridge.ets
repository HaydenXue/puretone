import { formProvider, formBindingData } from '@kit.FormKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { image } from '@kit.ImageKit';
import { CardPresence } from './CardPresence';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneForm';

const STATE_FILE: string = 'melune_card_state.json';
const FORMS_FILE: string = 'melune_card_forms.json';
const COVER_FILE: string = 'melune_card_cover.img';
/**
 * 缓存封面文件「是哪一首的封面」的戳记（内容 = 封面 URL 指纹）。
 * 卡片进程重启后只能读到"当前那张图"，必须靠这个戳记确认它和 STATE_FILE 里
 * 的歌名是同一首，否则会出现「新封面 + 上一首歌名」的混搭。
 */
const COVER_STAMP_FILE: string = 'melune_card_cover.stamp';
/** 心跳回推间隔；卡片那边用 7s 窗口判活，留两次容错 */
const HEARTBEAT_PUSH_MS: number = 2500;

/** 卡片没有封面取色时的兜底底色（与卡片默认卡面一致） */
const TINT_TOP: string = '#3D3D3F';
const TINT_BOT: string = '#343436';

/** 卡片需要的播放态快照（字段名与 MeluneCardAbility 保持一致） */
export interface CardSnapshot {
  title: string;
  artist: string;
  lyric: string;
  cover: string;
  playing: boolean;
  positionMs: number;
  durationMs: number;
  /** 曲目序号（= native 的 trackSeq）：用来丢掉「上一首的旧快照晚到」把它刷回旧歌 */
  seq: number;
  /** 当前曲目是否已收藏（Web 的「我喜欢」状态，卡片上的红心靠它点亮） */
  favorite: boolean;
}

/** 落盘给卡片进程读的状态（快照 + 封面取色算出的卡面渐变） */
interface CardStateFile {
  title: string;
  artist: string;
  lyric: string;
  cover: string;
  playing: boolean;
  positionMs: number;
  durationMs: number;
  tintTop: string;
  tintBot: string;
  seq: number;
  coverTag: string;
  /** 收藏态一起落盘：App 被杀后卡片进程重推 payload 时，红心不能丢 */
  favorite?: boolean;
}

/**
 * 桌面卡片的"推"通道。
 *
 * 卡片进程不知道卡片上有哪些实例，所以在 onAddForm 里把 formId + 尺寸写进
 * filesDir/melune_card_forms.json；这里读这个文件拿到全部 formId，
 * 再用 formProvider.updateForm 一张一张推。
 *
 * 写文件是给"进程被杀后重新创建卡片"用的兜底数据，updateForm 是实时刷新。
 */
export class FormBridge {
  private context: common.UIAbilityContext | null = null;
  private lastPushAt: number = 0;
  /** 上次心跳回推时间：暂停态降频用，避免每 2.5s 白推一次卡片 */
  private lastHeartbeatPushAt: number = 0;
  private lastKey: string = '';
  private pending: CardSnapshot | null = null;
  private flushing: boolean = false;
  private coverUrl: string = '';
  private downloading: boolean = false;
  /** 下载进行中又切了歌：先记下来，等当前这张下完立刻接着下 */
  private nextCoverUrl: string = '';
  private knownIds: string = '';
  private coverFd: number = -1;
  private queued: boolean = false;
  /** 上一次给卡片排「保命刷新」的时间，避免每次推数据都排一遍 */
  private lastRefreshAt: number = 0;
  /** 封面取色结果，只有 tintUrl 与当前封面一致时才用（防止新歌用旧色） */
  private tintUrl: string = '';
  private tintTop: string = TINT_TOP;
  private tintBot: string = TINT_BOT;
  /** 上一次推下去的播放态/歌名：用来判断这次变化能不能绕过节流 */
  private lastPlaying: boolean = false;
  private lastTitle: string = '';
  /** 已经接受过的最大曲目序号：小于它的快照一律丢掉（防止切歌瞬间的旧数据把卡片刷回上一首） */
  private lastSeq: number = 0;
  /** 上次落盘内容的指纹：心跳这类「数据没变」的推送不重复写盘 */
  private stateKey: string = '';
  /** 卡片 id 列表的内存缓存（避免每次推都同步读一次盘） */
  private formsCache: Record<string, number> = {};
  private formsAt: number = 0;
  /** 注册表文件的 mtime：没变就不重复解析（省 IO/CPU，也省唤醒） */
  private formsMtime: number = -1;

  attach(context: common.UIAbilityContext): void {
    this.context = context;
    // 卡片是另一个进程添加的，加完不会通知主应用；轮询注册表，一有新卡就补推一次。
    // 3s 一次足够（用户加完卡片不可能 3s 内就点按钮），2s 只会白读盘。
    setInterval(() => {
      this.checkForms();
    }, 3000);
    // 心跳回推：卡片 UI 靠 payload 里的 hb 判断「App 在不在」，
    // 在 → 发 message 静默控制；不在 → 走 router 带参拉起 App（见 MeluneCard.act）。
    // 暂停时没有进度/歌词变化，10s 推一次就够（卡片判活窗口 12s，留一次容错）。
    this.lastHeartbeatPushAt = Date.now();
    setInterval(() => {
      this.pushHeartbeat();
    }, HEARTBEAT_PUSH_MS);
  }

  /** 每隔几秒把「我还活着」推给所有卡片，让卡片 UI 能在点击那一刻判断 App 在不在 */
  private pushHeartbeat(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    // 没有任何卡片：没人读，别推（也顺手别写状态文件）
    if (!CardPresence.hasCards()) {
      return;
    }
    // 暂停态不播也没歌词走动，10s 一次就够；播放态保持 2.5s 让进度/歌词跟上
    const gap: number = CardPresence.isPlaying() ? HEARTBEAT_PUSH_MS : 10000;
    if (Date.now() - this.lastHeartbeatPushAt < gap - 200) {
      return;
    }
    this.lastHeartbeatPushAt = Date.now();
    if (this.pending === null) {
      // 还没播过任何东西：用卡片那份快照兜底，保证心跳一样能推出去
      const snapshot: CardSnapshot | null = this.readStateSnapshot(ctx);
      if (snapshot === null) {
        return;
      }
      this.pending = snapshot;
    }
    this.lastPushAt = 0;
    this.lastKey = '';
    void this.flush();
  }

  private checkForms(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    const forms: Record<string, number> = this.readForms(ctx);
    this.formsCache = forms;
    this.formsAt = Date.now();
    const key: string = Object.keys(forms).sort().join(',');
    // 告诉心跳那边「还有没有卡片要看」：没有就彻底不写盘
    CardPresence.setCards(Object.keys(forms).length);
    if (key === this.knownIds) {
      return;
    }
    this.knownIds = key;
    if (key.length === 0) {
      return;
    }
    const snapshot: CardSnapshot | null = this.pending === null
      ? this.readStateSnapshot(ctx) : this.pending;
    if (snapshot === null) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'new card detected, push current state');
    this.pending = snapshot;
    this.lastKey = '';
    this.lastPushAt = 0;
    void this.flush();
  }

  /** 主应用刚起来还没播放过时，用卡片那份快照兜底 */
  private readStateSnapshot(ctx: common.UIAbilityContext): CardSnapshot | null {
    const path: string = `${ctx.filesDir}/${STATE_FILE}`;
    try {
      if (!fileIo.accessSync(path)) {
        return null;
      }
      const parsed = JSON.parse(fileIo.readTextSync(path)) as CardSnapshot;
      const snapshot: CardSnapshot = {
        title: parsed.title === undefined ? '' : parsed.title,
        artist: parsed.artist === undefined ? '' : parsed.artist,
        lyric: parsed.lyric === undefined ? '' : parsed.lyric,
        cover: parsed.cover === undefined ? '' : parsed.cover,
        playing: parsed.playing === true,
        positionMs: parsed.positionMs === undefined ? 0 : parsed.positionMs,
        durationMs: parsed.durationMs === undefined ? 0 : parsed.durationMs,
        seq: parsed.seq === undefined ? 0 : parsed.seq,
        favorite: parsed.favorite === true
      };
      return snapshot;
    } catch (error) {
      return null;
    }
  }

  /** 播放态变化时调用；内部做 1s 节流 + 去重，避免刷爆 updateForm */
  push(snapshot: CardSnapshot): void {
    if (this.context === null) {
      return;
    }
    // 上一首的旧快照晚到（切歌瞬间 prepared / timeUpdate 回调还在跑）：直接丢掉。
    // 否则「旧歌名 + 新封面」这组混搭会被原样推回卡片，用户就看见卡片跳回上一首。
    if (snapshot.seq < this.lastSeq) {
      return;
    }
    // 同一首内部的空标题（加载失败 / 换源空档）保留上一次有效信息；
    // 跨曲时新歌的 meta 可能还没下来，空标题必须放行 —— 否则 pending 永远停在上一首，
    // 之后每 2.5s / 10s 的心跳都会把上一首整份重推一遍。
    if (snapshot.seq === this.lastSeq && snapshot.title === '' && this.lastTitle !== '') {
      return;
    }
    this.pending = snapshot;
    this.lastSeq = snapshot.seq;
    CardPresence.setPlaying(snapshot.playing);
    const key: string = `${snapshot.title}|${snapshot.artist}|${snapshot.playing}|${snapshot.lyric}|${snapshot.positionMs}`;
    const now: number = Date.now();
    // 播放/暂停、切歌是「按下去就必须马上有反应」的，不能被节流压住
    // （以前 900ms 节流对播放态也生效，所以点播控有时立刻变、有时慢半拍）
    const critical: boolean = snapshot.playing !== this.lastPlaying || snapshot.title !== this.lastTitle;
    this.lastPlaying = snapshot.playing;
    this.lastTitle = snapshot.title;
    if (!critical) {
      if (key === this.lastKey && now - this.lastPushAt < 5000) {
        return;
      }
      if (now - this.lastPushAt < 900) {
        return;
      }
    }
    this.lastPushAt = now;
    this.lastKey = key;
    void this.flush();
  }

  /** 立刻推一次（切歌、暂停这类关键变化用） */
  pushNow(snapshot: CardSnapshot): void {
    if (this.context === null) {
      return;
    }
    if (snapshot.seq < this.lastSeq) {
      return;
    }
    if (snapshot.seq === this.lastSeq && snapshot.title === '' && this.lastTitle !== '') {
      return;
    }
    this.pending = snapshot;
    this.lastSeq = snapshot.seq;
    this.lastPushAt = Date.now();
    CardPresence.setPlaying(snapshot.playing);
    this.lastPlaying = snapshot.playing;
    this.lastTitle = snapshot.title;
    this.lastKey = `${snapshot.title}|${snapshot.artist}|${snapshot.playing}|${snapshot.lyric}|${snapshot.positionMs}|${snapshot.favorite}`;
    void this.flush();
  }

  private async flush(): Promise<void> {
    if (this.flushing) {
      this.queued = true;
      return;
    }
    const snapshot: CardSnapshot | null = this.pending;
    const ctx = this.context;
    if (snapshot === null || ctx === null) {
      return;
    }
    this.flushing = true;
    try {
      // 封面也算进指纹：封面换了而歌名没变（同一首歌换了图）也要重写状态，
      // 否则卡片进程手里的 STATE_FILE.coverTag 会一直是旧的，封面戳记对不上就不敢给图
      const stateKey: string = `${snapshot.seq}|${snapshot.title}|${snapshot.playing}|${snapshot.positionMs}|${snapshot.lyric}|${snapshot.favorite}|${this.tintTop}|${this.coverTag(snapshot.cover)}`;
      if (stateKey !== this.stateKey) {
        this.stateKey = stateKey;
        this.writeState(ctx, snapshot);
      }
      const forms: Record<string, number> = this.cachedForms(ctx);
      const ids: string[] = Object.keys(forms);
      if (ids.length === 0) {
        this.ensureCover(ctx, snapshot.cover);
        return;
      }
      // 封面走 formImages：卡片进程读不到主应用沙箱里的网络图，只能把图片字节以 fd 形式交给它
      const coverPath: string = `${ctx.cacheDir}/${COVER_FILE}`;
      const hasCover: boolean = snapshot.cover.length > 0 && this.coverUrl === snapshot.cover
        && fileIo.accessSync(coverPath);
      // fd 常驻：卡片渲染进程读图是异步的，提前 close 会让封面变白
      let fd: number = -1;
      if (hasCover) {
        fd = this.ensureCoverFd(coverPath);
      }
      for (const formId of ids) {
        const data: Record<string, Object> = this.payload(snapshot, forms[formId]);
        if (fd >= 0) {
          // 图片名带上「封面指纹 + formId」：同一张卡换歌要换名字才会换图，
          // 不同卡片各用各的名字，避免渲染进程按名字缓存导致新卡拿不到图
          const imageName: string = `cover${this.coverTag(snapshot.cover)}f${formId}`;
          const images: Record<string, number> = {};
          images[imageName] = fd;
          data['cover'] = `memory://${imageName}`;
          data['formImages'] = images;
        } else {
          // 新封面还没落缓存：宁可先给占位符，也不能把上一首的封面继续挂在卡上
          // （卡片进程读不到 https 图，推 URL 字符串等于什么都不做，旧图就会一直留着）
          data['cover'] = '';
        }
        await formProvider.updateForm(formId, formBindingData.createFormBindingData(data))
          .catch((error: BusinessError) => {
            hilog.warn(DOMAIN, TAG, 'updateForm %{public}s failed code=%{public}d %{public}s',
              formId, error.code, error.message);
          });
      }
      this.scheduleSelfHeal(ids);
      this.ensureCover(ctx, snapshot.cover);
    } finally {
      this.flushing = false;
      if (this.queued) {
        this.queued = false;
        void this.flush();
      }
    }
  }

  /**
   * 保命刷新：App 被系统硬杀（force-stop / OOM）时没有任何回调能通知卡片，
   * 卡片上的「暂停」双竖条就会一直挂着。这里在 App 还活着的时候给每张卡排一次
   * 「5 分钟后刷新」，到点由系统拉起卡片进程 onUpdateForm，那时心跳已经过期，
   * payload 会把 playing 收敛成 false，图标自然回到 ▶。
   */
  private scheduleSelfHeal(ids: string[]): void {
    const now: number = Date.now();
    if (now - this.lastRefreshAt < 60000) {
      return;
    }
    this.lastRefreshAt = now;
    for (const formId of ids) {
      formProvider.setFormNextRefreshTime(formId, 5)
        .catch((error: BusinessError) => {
          hilog.warn(DOMAIN, TAG, 'setFormNextRefreshTime failed code=%{public}d %{public}s',
            error.code, error.message);
        });
    }
  }

  /** 封面 URL → 短指纹，用来给 formImages 里的图片起不重复的名字 */
  private coverTag(url: string): string {
    let hash: number = 0;
    for (let i = 0; i < url.length; i++) {
      hash = (hash * 31 + url.charCodeAt(i)) % 1000003;
    }
    return `${hash}`;
  }

  /**
   * 记下缓存里这张封面是哪一首的（内容 = 指纹）。
   * 卡片扩展进程重启后只能看到「当前那个图片文件」，靠它确认图片和 STATE_FILE 的歌名同源。
   */
  private writeCoverStamp(ctx: common.UIAbilityContext, url: string): void {
    const path: string = `${ctx.filesDir}/${COVER_STAMP_FILE}`;
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, this.coverTag(url));
      fileIo.closeSync(file);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'write cover stamp failed: %{public}s', err.message);
    }
  }

  /** 封面 fd 只开一次，换歌时替换 */
  private ensureCoverFd(path: string): number {
    if (this.coverFd >= 0) {
      return this.coverFd;
    }
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
      this.coverFd = file.fd;
      return this.coverFd;
    } catch (error) {
      this.coverFd = -1;
      return -1;
    }
  }

  private closeCoverFd(): void {
    if (this.coverFd < 0) {
      return;
    }
    try {
      fileIo.closeSync(this.coverFd);
    } catch (error) {
      // 忽略
    }
    this.coverFd = -1;
  }

  /** 封面只在换歌时下一次，落缓存后下次 flush 就能带上 */
  private ensureCover(ctx: common.UIAbilityContext, url: string): void {
    if (url.length === 0 || !url.startsWith('http')) {
      return;
    }
    if (url === this.coverUrl) {
      // 缓存文件里就是这张，直接用
      return;
    }
    // 本地音乐的封面是 WebView 内部资源地址（https://melune.local/__melune/media?p=<本地文件>），
    // 这个域名只存在于 WebView 的资源拦截里，ArkTS 的 http 根本解析不了 ——
    // 以前这里一律走 http，导致本地歌曲的卡片封面永远是空的。直接按 p= 的文件路径拷一份。
    const localPath: string = this.localMediaPath(url);
    if (localPath.length > 0) {
      this.copyLocalCover(ctx, url, localPath);
      return;
    }
    if (this.downloading) {
      // 正在下上一张：排进队列，等它下完立刻接着下这张，不丢
      this.nextCoverUrl = url;
      return;
    }
    hilog.info(DOMAIN, TAG, 'ensureCover start len=%{public}d', url.length);
    const target: string = `${ctx.cacheDir}/${COVER_FILE}`;
    this.downloading = true;
    this.nextCoverUrl = '';
    const request = http.createHttp();
    request.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      connectTimeout: 8000,
      readTimeout: 8000
    }).then((response: http.HttpResponse) => {
      if (response.responseCode !== 200 || response.result === undefined) {
        hilog.warn(DOMAIN, TAG, 'cover http %{public}d', response.responseCode);
        return;
      }
      const buffer: ArrayBuffer = response.result as ArrayBuffer;
      const file = fileIo.openSync(target, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, buffer);
      fileIo.closeSync(file);
      hilog.info(DOMAIN, TAG, 'cover cached %{public}d bytes', buffer.byteLength);
      // 写完才更新 coverUrl / 关旧 fd：让 coverUrl 永远等于缓存文件里那张图，
      // 否则下载期间 flush 会拿「新 URL + 旧字节」组成错误的图片名
      this.closeCoverFd();
      this.coverUrl = url;
      this.writeCoverStamp(ctx, url);
      this.tintUrl = '';
      this.lastPushAt = 0;
      this.lastKey = '';
      // 先按「无取色」推一次（新歌立刻换封面），取色算完再补推一次改底色。
      // 注意这里推的是 pending 里的歌名：切歌时如果新歌 meta 还没到，卡片会短暂显示
      // 上一首的歌名（配套的是上一首的封面），绝不会出现「新封面 + 旧歌名」的混搭。
      void this.flush();
      this.extractTint(target, url);
    }).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'cover download failed %{public}s', error.message);
    }).finally(() => {
      this.downloading = false;
      request.destroy();
      const next: string = this.nextCoverUrl;
      if (next.length > 0 && next !== this.coverUrl) {
        this.nextCoverUrl = '';
        this.ensureCover(ctx, next);
      }
    });
  }

  /** 从 WebView 内部资源地址里取出本地文件路径；不是这类地址就返回空串 */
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

  /** 本地封面直接拷进缓存，绕开 http（同步小文件拷贝，几十 KB，代价可忽略） */
  private copyLocalCover(ctx: common.UIAbilityContext, url: string, source: string): void {
    const target: string = `${ctx.cacheDir}/${COVER_FILE}`;
    try {
      if (!fileIo.accessSync(source)) {
        hilog.warn(DOMAIN, TAG, 'local cover missing %{public}s', source);
        return;
      }
      fileIo.copyFileSync(source, target);
      this.closeCoverFd();
      this.coverUrl = url;
      this.writeCoverStamp(ctx, url);
      this.tintUrl = '';
      this.lastPushAt = 0;
      this.lastKey = '';
      void this.flush();
      this.extractTint(target, url);
      hilog.info(DOMAIN, TAG, 'local cover cached');
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'local cover copy failed %{public}s', `${error}`);
    }
  }

  /**
   * 封面取色：卡片底色跟着封面的主色走（华为音乐卡就是这么做的）。
   *
   * 做法：把封面缩到 24×24 再读像素，丢掉纯黑/纯白/极浅的像素，
   * 按饱和度加权平均出主色；最后只保留色相与饱和度，明度强制压到深色区间，
   * 这样无论封面多亮多花，卡片都是「深色调 + 白字」，字永远读得清。
   */
  private extractTint(path: string, url: string): void {
    this.computeTint(path, url).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'tint failed %{public}s', error.message);
    });
  }

  private async computeTint(path: string, url: string): Promise<void> {
    let source: image.ImageSource | null = null;
    try {
      source = image.createImageSource(path);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'createImageSource %{public}s', err.message);
      return;
    }
    if (source === null) {
      return;
    }
    const w: number = 24;
    const h: number = 24;
    const pm: image.PixelMap = await source.createPixelMap({ desiredSize: { width: w, height: h } });
    const buffer: ArrayBuffer = new ArrayBuffer(w * h * 4);
    await pm.readPixelsToBuffer(buffer);
    const px: Uint8Array = new Uint8Array(buffer);
    let rs: number = 0;
    let gs: number = 0;
    let bs: number = 0;
    let weight: number = 0;
    for (let i = 0; i < w * h; i++) {
      const r: number = px[i * 4];
      const g: number = px[i * 4 + 1];
      const b: number = px[i * 4 + 2];
      const max: number = Math.max(r, Math.max(g, b));
      const min: number = Math.min(r, Math.min(g, b));
      if (max < 28 || min > 232) {
        continue; // 近黑 / 近白 不参与
      }
      const sat: number = max === 0 ? 0 : (max - min) / max;
      // 有彩色的像素权重更高，避免深灰背景把整体拉成灰色
      const k: number = 1 + sat * 2.5;
      rs += r * k;
      gs += g * k;
      bs += b * k;
      weight += k;
    }
    await pm.release();
    if (weight <= 0) {
      hilog.info(DOMAIN, TAG, 'tint skip (no usable pixels)');
      return;
    }
    const cr: number = Math.round(rs / weight);
    const cg: number = Math.round(gs / weight);
    const cb: number = Math.round(bs / weight);
    const top: string = this.tintTopOf(cr, cg, cb, 0.30);
    const bot: string = this.tintTopOf(cr, cg, cb, 0.185);
    this.tintUrl = url;
    this.tintTop = top;
    this.tintBot = bot;
    hilog.info(DOMAIN, TAG, 'tint %{public}d,%{public}d,%{public}d -> %{public}s / %{public}s',
      cr, cg, cb, top, bot);
    this.lastPushAt = 0;
    this.lastKey = '';
    await this.flush();
  }

  /** RGB → 固定明度的深色调（保留色相/饱和度，压暗到 l 指定的亮度） */
  private tintTopOf(r: number, g: number, b: number, l: number): string {
    const rf: number = r / 255;
    const gf: number = g / 255;
    const bf: number = b / 255;
    const max: number = Math.max(rf, Math.max(gf, bf));
    const min: number = Math.min(rf, Math.min(gf, bf));
    let h: number = 0;
    let s: number = 0;
    if (max !== min) {
      const d: number = max - min;
      const l0: number = (max + min) / 2;
      s = l0 > 0.5 ? d / (2 - max - min) : d / (max + min);
      if (max === rf) {
        h = ((gf - bf) / d + (gf < bf ? 6 : 0)) / 6;
      } else if (max === gf) {
        h = ((bf - rf) / d + 2) / 6;
      } else {
        h = ((rf - gf) / d + 4) / 6;
      }
    }
    // 饱和度给上下限：纯灰封面也给一点色，过花的封面收一收
    const s2: number = Math.min(0.62, Math.max(0.12, s));
    return this.hslToHex(h, s2, l);
  }

  private hslToHex(h: number, s: number, l: number): string {
    const hue: number = (l < 0.5 ? l * (1 + s) : l + s - l * s);
    const p: number = 2 * l - hue;
    const r: number = Math.round(this.hueToRgb(p, hue, h + 1 / 3) * 255);
    const g: number = Math.round(this.hueToRgb(p, hue, h) * 255);
    const b: number = Math.round(this.hueToRgb(p, hue, h - 1 / 3) * 255);
    return `#${this.hex2(r)}${this.hex2(g)}${this.hex2(b)}`;
  }

  private hueToRgb(p: number, q: number, t0: number): number {
    let t: number = t0;
    if (t < 0) {
      t += 1;
    }
    if (t > 1) {
      t -= 1;
    }
    if (t < 1 / 6) {
      return p + (q - p) * 6 * t;
    }
    if (t < 1 / 2) {
      return q;
    }
    if (t < 2 / 3) {
      return p + (q - p) * (2 / 3 - t) * 6;
    }
    return p;
  }

  private hex2(v: number): string {
    const clamped: number = Math.max(0, Math.min(255, v));
    const s: string = clamped.toString(16);
    return s.length < 2 ? `0${s}` : s;
  }

  private payload(snapshot: CardSnapshot, dimension: number): Record<string, Object> {
    const duration: number = snapshot.durationMs > 0 ? snapshot.durationMs : 1;
    const progress: number = Math.max(0, Math.min(100,
      Math.round((snapshot.positionMs / duration) * 100)));
    const data: Record<string, Object> = {};
    data['dimension'] = dimension;
    data['title'] = snapshot.title;
    data['artist'] = snapshot.artist;
    data['lyric'] = snapshot.lyric;
    data['cover'] = snapshot.cover;
    data['playing'] = snapshot.playing;
    data['progress'] = progress;
    data['timeText'] = `${this.clock(snapshot.positionMs)} / ${this.clock(snapshot.durationMs)}`;
    // 卡片底色 = 封面主色（取色还没算完 / 换歌瞬间用兜底灰，算完会补推一次）
    const tintOk: boolean = this.tintUrl.length > 0 && this.tintUrl === snapshot.cover;
    data['tintTop'] = tintOk ? this.tintTop : TINT_TOP;
    data['tintBot'] = tintOk ? this.tintBot : TINT_BOT;
    // 心跳时间戳：卡片 UI 点按钮那一刻拿 Date.now() 和它比，判断该发公共事件还是拉起 App
    data['hb'] = Date.now();
    // App 在推数据 = App 活着，清掉卡片上的「App 不在」标记
    data['dead'] = 0;
    // 曲目序号：卡片进程用它判断手里的落盘快照是不是又老了一首
    data['seq'] = snapshot.seq;
    // 收藏态：1 = 已收藏（卡片上红心实心），0 = 未收藏
    // 没在播放（没有曲目）时根本不存在收藏态：快照里往往还留着上一首的 favorite，
    // 直接推下去会让卡片出现「未在播放 + 红心实心」（用户反馈），这里压成 0。
    const hasTrackForFav: boolean = snapshot.title.length > 0;
    data['fav'] = hasTrackForFav && snapshot.favorite ? 1 : 0;
    return data;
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

  private writeState(ctx: common.UIAbilityContext, snapshot: CardSnapshot): void {
    const path: string = `${ctx.filesDir}/${STATE_FILE}`;
    // 取色一起落盘：App 被杀后由卡片扩展进程重推 payload，颜色不能丢
    const tintOk: boolean = this.tintUrl.length > 0 && this.tintUrl === snapshot.cover;
    // 封面戳记：只有「缓存文件里确实是这一版的图」才写，
    // 卡片进程拿它和 coverTag 比对，对不上就不给图（宁可没有封面，也不能张冠李戴）
    const coverTag: string = snapshot.cover.length > 0 && this.coverUrl === snapshot.cover
      ? this.coverTag(snapshot.cover) : '';
    const merged: CardStateFile = {
      title: snapshot.title,
      artist: snapshot.artist,
      lyric: snapshot.lyric,
      cover: snapshot.cover,
      playing: snapshot.playing,
      positionMs: snapshot.positionMs,
      durationMs: snapshot.durationMs,
      tintTop: tintOk ? this.tintTop : TINT_TOP,
      tintBot: tintOk ? this.tintBot : TINT_BOT,
      seq: snapshot.seq,
      coverTag: coverTag,
      favorite: snapshot.favorite
    };
    try {
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE
        | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, JSON.stringify(merged));
      fileIo.closeSync(file);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'write card state failed: %{public}s', err.message);
    }
  }

  private readForms(ctx: common.UIAbilityContext): Record<string, number> {
    const path: string = `${ctx.filesDir}/${FORMS_FILE}`;
    try {
      if (!fileIo.accessSync(path)) {
        this.formsMtime = -1;
        return this.formsCache;
      }
      // 先看 mtime：卡片注册表平时根本不变，每秒开文件读 JSON 纯属白费 IO 和 CPU。
      const stat = fileIo.statSync(path);
      const mtime: number = stat.mtime;
      if (mtime === this.formsMtime) {
        return this.formsCache;
      }
      this.formsMtime = mtime;
      const parsed = JSON.parse(fileIo.readTextSync(path)) as Record<string, number>;
      this.formsCache = parsed;
      return parsed;
    } catch (error) {
      return this.formsCache;
    }
  }

  /** 卡片 id 列表 1.5s 内复用，避免每次推数据都同步读盘（同步 I/O 卡的是主线程，点击就在这条线上） */
  private cachedForms(ctx: common.UIAbilityContext): Record<string, number> {
    const now: number = Date.now();
    if (now - this.formsAt < 1500) {
      return this.formsCache;
    }
    this.formsCache = this.readForms(ctx);
    this.formsAt = now;
    return this.formsCache;
  }
}

export const formBridge: FormBridge = new FormBridge();
