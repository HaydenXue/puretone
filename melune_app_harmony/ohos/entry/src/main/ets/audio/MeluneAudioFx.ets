import { processFile, processHead, processRest, prepareCache, FxRequest, HeadRequest, FxResult, CacheRequest, CacheResult } from 'libmelune_audio.so';
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0D00;
const TAG: string = 'MeluneAudioFx';

export interface SpatialState {
  id: string;
  name: string;
  source: string;
  path: string;
}

export interface BakeOutcome {
  ok: boolean;
  error: string;
  sampleRate: number;
  fromFrame: number;
  toFrame: number;
  totalFrames: number;
}

/** 合成脉冲的参数：decay 秒、damp 越高越闷、early 早期反射条数 */
interface BuiltinIr {
  name: string;
  decay: number;
  damp: number;
  early: number;
}

interface FileEntry {
  path: string;
  mtime: number;
  size: number;
}

/** 开箱可用的四个房间：合成 IR，内核侧按单位能量归一化后再卷积 */
const BUILTIN_IR_PRESETS: BuiltinIr[] = [
  { name: '内置 · 音乐厅', decay: 0.25, damp: 0.5, early: 5 },
  { name: '内置 · 小房间', decay: 0.09, damp: 0.25, early: 2 },
  { name: '内置 · 宽阔耳机', decay: 0.17, damp: 0.78, early: 1 },
  { name: '内置 · 现场 Live', decay: 0.22, damp: 0.32, early: 7 }
];

export interface LocalEffectItem {
  id: string;
  name: string;
  source: string;
  sizeBytes: number;
  addedAt: number;
}

export interface FxApplyResult {
  ok: boolean;
  cancelled?: boolean;
  id?: string;
  name?: string;
  error?: string;
}

export const EQ_PRESETS: Record<string, number[]> = {
  'flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'pop': [3, 3, 2.3, 0.7, -1.4, -4, -4, -3.2, -1.2, 3],
  'rock': [5, 5, 4.3, 3.4, 0.8, -1, -1, -0.6, 1.2, 5],
  'classical': [4, 4, 3.3, 2.4, 1.3, 0, 0, 0.4, 1.4, 4],
  'jazz': [3, 3, 2.3, 1.4, 1.7, -1, -1, -0.6, 0.4, 3],
  'electronic': [6, 6, 5.3, 1.8, -1.4, -4, -1.5, 0.8, 2.8, 6],
  'metal': [4, 4.1, 5.4, 4.7, 1.1, -2, -0.7, 0.8, 3.2, 4],
  'folk': [2, 2, 1.3, 0.4, 0.7, 2, 2, 1.6, 0.6, 2],
  'vocal': [-3.0, -2.5, -1.5, -0.5, 1.5, 3.6, 4.0, 4.2, 2.0, 1.5],
  'bass': [6.8, 6.0, 4.5, 2.5, 0.0, -1.5, -0.5, 0.4, 1.0, 1.2],
  'night': [1.5, 2.0, 1.5, 0.5, -0.5, -1.2, -3.2, -5.5, -9.5, -11.5],
  'live': [4.0, 3.5, 1.0, -2.0, -2.0, 0.8, 2.0, 3.6, 4.5, 5.0],
};

const BAND_COUNT: number = 10;

/**
 * 音频后处理：把系统解码出来的 PCM 做 10 段均衡 + 空间音效卷积，重新写成 WAV。
 * 所有状态与取文件/下载都收在这里，播放器只负责「拿处理好的文件换源」。
 */
export class AudioFx {
  private ctx: common.UIAbilityContext | null = null;
  private cacheDir: string = '';
  private storeDir: string = '';
  private bandsArr: number[] = [];
  private wetValue: number = 1;
  private spatial: SpatialState | null = null;
  /** 预解码正在进行 */
  private warmBusy: boolean = false;
  /** 正式处理正在进行：两者不能同时读写同一个 PCM 缓存 */
  private renderBusy: boolean = false;

  init(ctx: common.UIAbilityContext): void {
    this.ctx = ctx;
    this.cacheDir = `${ctx.cacheDir}/audiofx`;
    this.storeDir = `${ctx.filesDir}/spatialfx`;
    this.ensureDir(this.cacheDir);
    this.ensureDir(this.storeDir);
    // 音效内核就绪：cache 放渲好的无损成品，store 放「我的」空间音效脉冲
    hilog.info(DOMAIN, TAG, 'audiofx ready');
  }

  private ensureDir(path: string): void {
    // 注意：这个 SDK 下 accessSync 对不存在的路径是**抛异常**而不是返回 false，
    // 之前把 mkdir 写在同一个 try 里，目录不存在时直接被 catch 吃掉 → 建不出来。
    let exists = false;
    try {
      exists = fs.accessSync(path);
    } catch (error) {
      exists = false;
    }
    if (exists) {
      return;
    }
    try {
      fs.mkdirSync(path, true);
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'mkdir failed %{public}s %{public}d', path, err.code);
    }
  }

  setBands(bands: number[]): void {
    const next: number[] = [];
    for (let i = 0; i < BAND_COUNT; i++) {
      const raw = i < bands.length ? Number(bands[i]) : 0;
      const val = Number.isFinite(raw) ? Math.max(-12, Math.min(12, Math.round(raw * 10) / 10)) : 0;
      next.push(val);
    }
    this.bandsArr = next;
  }

  applyPreset(id: string): void {
    const preset = EQ_PRESETS[id];
    if (preset !== undefined) {
      this.setBands(preset);
    }
  }

  setWet(wet: number): void {
    const v = Number(wet);
    this.wetValue = Number.isFinite(v) ? Math.max(0, Math.min(1, v)) : 1;
  }

  wetMix(): number {
    return this.wetValue;
  }

  /**
   * 头段快渲染：只处理「当前位置往后 leadMs」，几秒就能换源听效果。
   * 返回摘要而不是 native 的 FxResult，免得 native 类型扩散到 channel。
   */
  async bakeHeadFor(srcPath: string, dstPath: string, positionMs: number,
    leadMs: number, totalMs: number): Promise<BakeOutcome> {
    const res: FxResult = await this.renderHead(srcPath, dstPath, positionMs, leadMs, totalMs);
    const out: BakeOutcome = {
      ok: res.ok === true,
      error: res.ok === true ? '' : `${res.error}`,
      sampleRate: Number(res.sampleRate),
      fromFrame: Number(res.fromFrame),
      toFrame: Number(res.toFrame),
      totalFrames: Number(res.totalFrames)
    };
    return out;
  }

  /** 均衡器是否真的在起作用（十段全 0 就等于关着） */
  eqEngaged(): boolean {
    return this.eqActive();
  }

  /**
   * 成品缓存名：按「源 + 当前参数签名」算，同一首歌同一套参数永远落到同一个文件。
   * 这样切歌时能先查缓存直接放处理版，不用再「先放原声、几秒后换源」那种中断。
   */
  cacheNameFor(srcKey: string): string {
    return `fx_${this.hash(`${srcKey}|${this.signature()}`)}.wav`;
  }

  /**
   * 用「给定参数签名」算成品名。冷启时 native 还没 init（signature() 还是默认值），
   * 但参数已经落在 fxstate 文件里，可以据此提前算出同一套参数会落到哪个文件。
   */
  nameWithSig(srcKey: string, sig: string): string {
    return `fx_${this.hash(`${srcKey}|${sig}`)}.wav`;
  }

  /** 成品缓存超过上限就按时间从旧到新清，避免越攒越大 */
  pruneCacheToLimit(maxBytes: number): void {
    try {
      const names = fs.listFileSync(this.cacheDir);
      const entries: FileEntry[] = [];
      let total = 0;
      for (const name of names) {
        if (!name.startsWith('fx_')) {
          continue;
        }
        const full = `${this.cacheDir}/${name}`;
        try {
          const st = fs.statSync(full);
          total += st.size;
          entries.push({ path: full, mtime: st.mtime * 1000, size: st.size });
        } catch (error) {
          continue;
        }
      }
      if (total <= maxBytes) {
        return;
      }
      entries.sort((a: FileEntry, b: FileEntry) => a.mtime - b.mtime);
      for (const e of entries) {
        if (total <= maxBytes) {
          break;
        }
        this.removeQuiet(e.path);
        this.removeQuiet(`${e.path}.full`);
        total -= e.size;
      }
    } catch (error) {
      // 目录没建好就忽略
    }
  }

  /**
   * 内置空间音效：直接用合成脉冲写成 24bit 的短 IR 太浪费，这里写 16bit 单声道 WAV。
   * 内核会按「单位能量」归一化，所以只要衰减形状合理就能听出房间感。
   */
  ensureBuiltins(): void {
    this.ensureDir(this.storeDir);
    for (const preset of BUILTIN_IR_PRESETS) {
      const path = `${this.storeDir}/${preset.name}.wav`;
      try {
        if (fs.accessSync(path) && fs.statSync(path).size > 2048) {
          continue;
        }
      } catch (error) {
        // 还没生成
      }
      this.writeImpulseWav(path, preset);
    }
  }

  private writeImpulseWav(path: string, preset: BuiltinIr): void {
    const rate = 44100;
    const frames = Math.max(256, Math.round(rate * preset.decay));
    const data = new Int16Array(frames);
    // 直达声：不归一化得离谱，靠内核再压一次
    data[0] = 28000;
    // 早期反射：错开几毫秒，给「墙」的存在感
    for (let i = 0; i < preset.early; i++) {
      const at = Math.round(rate * (0.0035 + i * 0.0113));
      if (at < frames) {
        const amp = Math.round(15000 / (1 + i * 1.5));
        data[at] = Math.max(-32767, Math.min(32767, data[at] + (i % 2 === 0 ? amp : -amp)));
      }
    }
    // 扩散尾巴：伪随机噪声过一阶低通再乘指数包络
    let seed = 20261231;
    let lp = 0;
    for (let i = 1; i < frames; i++) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      const noise = (seed / 1073741824) - 1;
      lp = lp * (1 - preset.damp) + noise * preset.damp;
      const t = i / frames;
      const env = Math.exp(-6.0 * t) * (1 - t);
      const v = Math.round(lp * env * 12000);
      data[i] = Math.max(-32767, Math.min(32767, data[i] + v));
    }
    const byteLen = frames * 2;
    const buf = new ArrayBuffer(44 + byteLen);
    const view = new DataView(buf);
    const ascii = (offset: number, text: string): void => {
      for (let i = 0; i < text.length; i++) {
        view.setUint8(offset + i, text.charCodeAt(i));
      }
    };
    ascii(0, 'RIFF');
    view.setUint32(4, 36 + byteLen, true);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    view.setUint32(16, 16, true);
    view.setUint16(20, 1, true);
    view.setUint16(22, 1, true);
    view.setUint32(24, rate, true);
    view.setUint32(28, rate * 2, true);
    view.setUint16(32, 2, true);
    view.setUint16(34, 16, true);
    ascii(36, 'data');
    view.setUint32(40, byteLen, true);
    for (let i = 0; i < frames; i++) {
      view.setInt16(44 + i * 2, data[i], true);
    }
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      // 这个 SDK 的 writeSync 只认 ArrayBuffer，传 Uint8Array 会报 13900020
      fs.writeSync(file.fd, buf);
      fs.closeSync(file);
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'builtin ir failed %{public}d %{public}s', err.code, path);
    }
  }

  /** 正在解码/处理（预热或即时渲染），后台补齐要让路 */
  busy(): boolean {
    return this.renderBusy || this.warmBusy;
  }

  activeSpatial(): SpatialState | null {
    return this.spatial;
  }

  private eqActive(): boolean {
    for (const v of this.bandsArr) {
      if (Math.abs(v) >= 0.1) {
        return true;
      }
    }
    return false;
  }

  isActive(): boolean {
    return this.eqActive() || this.spatial !== null;
  }

  signature(): string {
    // 归一化后再拼：Dart 和 fxstate 两条来路的数值可能只是浮点表示不同（2 与 2.0000001），
    // 拼成字符串就会算出两个不同的成品名，冷启时表现为「先放一份、0.8s 后又换一份」。
    const bands = this.bandsArr.map((v: number) => {
      const r: number = Math.round(v * 10) / 10;
      return r === 0 ? '0' : `${r}`;
    }).join(',');
    const ir = this.spatial === null ? '' : this.spatial.path;
    return `${bands}|${ir}|${Math.round(this.wetValue * 100)}`;
  }

  bands(): number[] {
    return this.bandsArr;
  }

  private delay(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  /** 把源文件处理后写到 dstPath；失败时返回 native 给出的原因 */
  async render(srcPath: string, dstPath: string): Promise<FxResult> {
    // 预解码若在跑，稍等一下直接复用它的缓存，比两个任务抢同一个文件快也安全
    let waited = 0;
    while (this.warmBusy && waited < 20000) {
      await this.delay(40);
      waited += 40;
    }
    this.renderBusy = true;
    const irPath = this.spatial === null ? '' : this.spatial.path;
    const pcmPath = this.pcmCachePath(srcPath);
    const request: FxRequest = {
      srcPath: srcPath,
      dstPath: dstPath,
      irPath: irPath,
      bands: this.bandsArr,
      wetMix: this.wetValue,
      pcmCachePath: pcmPath
    };
    try {
      const res: FxResult = await processFile(request);
      return res;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'render failed');
      const failure: FxResult = {
        ok: false,
        error: '音频后处理失败',
        sampleRate: 0,
        channels: 0,
        durationMs: 0,
        fromFrame: 0,
        toFrame: 0,
        totalFrames: 0
      };
      return failure;
    } finally {
      this.renderBusy = false;
    }
  }

  /**
   * 头段快渲染：只为「当前位置往后 leadMs」做处理，几秒就能换源听效果。
   * 用自己的一份临时 PCM（head_*.pcm），不跟后台预热抢同一个缓存文件，
   * 所以不用等预热跑完，解码也只解到需要的位置为止。
   */
  async renderHead(srcPath: string, dstPath: string, positionMs: number, leadMs: number,
                   totalMs: number): Promise<FxResult> {
    this.renderBusy = true;
    const irPath = this.spatial === null ? '' : this.spatial.path;
    const request: HeadRequest = {
      srcPath: srcPath,
      dstPath: dstPath,
      irPath: irPath,
      bands: this.bandsArr,
      wetMix: this.wetValue,
      pcmCachePath: this.headPcmPath(srcPath),
      positionMs: positionMs > 0 ? positionMs : 0,
      leadMs: leadMs > 0 ? leadMs : 20000,
      fullPcmPath: this.fullPcmCachePath(srcPath),
      // 用播放器报的原始时长撑满成品长度，避免「选了音效歌就变短」
      totalMs: totalMs > 0 ? totalMs : 0
    };
    try {
      const res: FxResult = await processHead(request);
      return res;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'renderHead failed');
      return this.failure('音频效果处理失败');
    } finally {
      this.renderBusy = false;
    }
  }

  /**
   * 后台补齐整首：不换源，只把头段之外的音频也按同一套参数写进成品。
   * 用独立的 rest_*.pcm 解码（不碰头段与预热共用的缓存），跑完再把它
   * 改名成正式 PCM 缓存，之后同一首歌再调参数就不必再解码。
   */
  async renderRest(srcPath: string, dstPath: string): Promise<FxResult> {
    const irPath = this.spatial === null ? '' : this.spatial.path;
    const main = this.fullPcmCachePath(srcPath);
    let cachePath = this.restPcmPath(srcPath);
    let adopt = true;
    // 整首 PCM 缓存已经完整（预热或上一次补齐留下的）就直接拿它当输入，
    // 不再解一遍，也不必再改名
    try {
      if (fs.accessSync(main) && fs.statSync(main).size > 1024 * 1024) {
        cachePath = main;
        adopt = false;
      }
    } catch (error) {
      // 没有完整缓存，按临时 PCM 走
    }
    const request: FxRequest = {
      srcPath: srcPath,
      dstPath: dstPath,
      irPath: irPath,
      bands: this.bandsArr,
      wetMix: this.wetValue,
      pcmCachePath: cachePath
    };
    try {
      const res: FxResult = await processRest(request);
      if (adopt) {
        if (res.ok && res.totalFrames > 0) {
          this.adoptPcmCache(cachePath, srcPath);
        } else if (res.cancelled === true && res.totalFrames > 0) {
          // 被打断时整首已经解码完了：留着这份 PCM，下一次调参数就不用再解
          this.adoptPcmCache(cachePath, srcPath);
        } else {
          this.removeQuiet(cachePath);
        }
      }
      return res;
    } catch (error) {
      if (adopt) {
        this.removeQuiet(cachePath);
      }
      hilog.error(DOMAIN, TAG, 'renderRest failed');
      return this.failure('音频效果补齐失败');
    }
  }

  private failure(message: string): FxResult {
    const res: FxResult = {
      ok: false,
      error: message,
      sampleRate: 0,
      channels: 0,
      durationMs: 0,
      fromFrame: 0,
      toFrame: 0,
      totalFrames: 0
    };
    return res;
  }

  /**
   * 清掉历史成品（fx_*.wav 与它们的 .full 戳），keep 传空就全清。
   * 换曲时调一次：之前这些成品只在特定路径各删各的，漏掉的会一直堆在缓存里
   * （实测一位用户积累了两百多 MB）。
   */
  pruneBaked(keep: string): void {
    try {
      const names = fs.listFileSync(this.cacheDir);
      for (const name of names) {
        if (!name.startsWith('fx_')) {
          continue;
        }
        const full = `${this.cacheDir}/${name}`;
        if (keep.length > 0 && (full === keep || full === `${keep}.full`)) {
          continue;
        }
        this.removeQuiet(full);
      }
    } catch (error) {
      // 目录没建好时忽略
    }
  }

  /** 把补齐时解出来的完整 PCM 改名成正式缓存；同一时间只留最近一份 */
  private adoptPcmCache(tempPcm: string, srcPath: string): void {
    try {
      const main = this.pcmCachePath(srcPath);
      fs.renameSync(tempPcm, main);
    } catch (error) {
      this.removeQuiet(tempPcm);
    }
  }

  private headPcmPath(srcPath: string): string {
    this.ensureDir(this.cacheDir);
    return `${this.cacheDir}/head_${this.hash(srcPath)}_${this.fileSize(srcPath)}.pcm`;
  }

  /** 整首 PCM 缓存路径：存在且完整时头段渲染可以直接复用，不必再解码一遍 */
  private fullPcmCachePath(srcPath: string): string {
    return `${this.cacheDir}/pcm_${this.hash(srcPath)}_${this.fileSize(srcPath)}.pcm`;
  }

  private restPcmPath(srcPath: string): string {
    this.ensureDir(this.cacheDir);
    return `${this.cacheDir}/rest_${this.hash(srcPath)}_${this.fileSize(srcPath)}_${Date.now()}.pcm`;
  }

  private fileSize(path: string): number {
    try {
      return fs.statSync(path).size;
    } catch (error) {
      return 0;
    }
  }

  /** 换曲时清掉别的歌留在这儿的头段 / 补齐临时 PCM，省空间 */
  beginTrack(srcPath: string): void {
    const head = this.headPcmPath(srcPath);
    try {
      const names = fs.listFileSync(this.cacheDir);
      for (const name of names) {
        if (!name.startsWith('head_') && !name.startsWith('rest_')) {
          continue;
        }
        const full = `${this.cacheDir}/${name}`;
        if (full === head) {
          continue;
        }
        this.removeQuiet(full);
      }
      // 当前这首歌自己的头段缓存留着：同一首再调参数可以直接复用
    } catch (error) {
      // 目录没建好时忽略
    }
  }

  /**
   * 解码结果缓存：同一首歌反复调均衡 / 换空间音效时直接复用 PCM，
   * 不必每次都重新解码整首（之前「调完要等十几秒」主要耗在解码上）。
   */
  private pcmCachePath(srcPath: string): string {
    this.ensureDir(this.cacheDir);
    let size = 0;
    try {
      size = fs.statSync(srcPath).size;
    } catch (error) {
      size = 0;
    }
    const target = `${this.cacheDir}/pcm_${this.hash(srcPath)}_${size}.pcm`;
    this.prunePcm(target);
    return target;
  }

  /** PCM 缓存很占空间（一首五分钟的歌约 50MB），只留最近这一个 */
  private prunePcm(keep: string): void {
    try {
      const names = fs.listFileSync(this.cacheDir);
      for (const name of names) {
        if (!name.startsWith('pcm_') || !name.endsWith('.pcm')) {
          continue;
        }
        const full = `${this.cacheDir}/${name}`;
        if (full === keep) {
          continue;
        }
        try {
          fs.unlinkSync(full);
        } catch (error) {
          // 正被读写就跳过，下次再清
        }
      }
    } catch (error) {
      // 目录没建好时忽略
    }
  }

  /**
   * 预解码：换曲后的空闲时间先把 PCM 缓存填好，
   * 之后用户再调均衡 / 空间音效就只剩处理时间，能做到秒级生效。
   */
  async warm(srcPath: string): Promise<void> {
    if (this.renderBusy || this.warmBusy) {
      return;
    }
    const pcmPath = this.pcmCachePath(srcPath);
    try {
      if (fs.accessSync(pcmPath) && fs.statSync(pcmPath).size > 1024 * 1024) {
        return;
      }
    } catch (error) {
      // 缓存还没建，继续解码
    }
    this.warmBusy = true;
    const request: CacheRequest = {
      srcPath: srcPath,
      pcmCachePath: pcmPath
    };
    try {
      const res: CacheResult = await prepareCache(request);
      if (!res.ok) {
        hilog.warn(DOMAIN, TAG, 'warm cache failed %{public}s', res.error);
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'warm cache threw');
    } finally {
      this.warmBusy = false;
    }
  }

  /** 网络音频先落到本地缓存再处理；本地文件直接返回原路径 */
  /** 网络曲目是否已经有本地副本：有的话开播前就能先渲染效果，不必等下载 */
  hasCachedSource(url: string): boolean {
    const u = url.trim();
    if (u.length === 0) {
      return false;
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      return true;
    }
    const target = `${this.cacheDir}/src_${this.hash(u)}${this.extOf(u)}`;
    try {
      if (fs.accessSync(target)) {
        return fs.statSync(target).size > 2048;
      }
    } catch (error) {
      return false;
    }
    return false;
  }

  async ensureLocalFile(url: string, headers?: Record<string, string>): Promise<string> {
    const u = url.trim();
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      return u;
    }
    const key = this.hash(u);
    const target = `${this.cacheDir}/src_${key}${this.extOf(u)}`;
    try {
      if (fs.accessSync(target)) {
        const size = fs.statSync(target).size;
        if (size > 2048) {
          return target;
        }
      }
    } catch (error) {
      // 缓存不存在，继续下载
    }
    const httpRequest = http.createHttp();
    try {
      // 整首无损 25~40MB：先试流式（边收边写盘），一次性攒进 ArrayBuffer 再写盘
      // 在真机上会偶发 2300028「Failed to write the received data to the disk or application」。
      try {
        if (await this.streamToFile(u, target, headers)) {
          return target;
        }
      } catch (streamError) {
        // 流式失败再退回整包下载
      }
      const response = await httpRequest.request(u, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 20000,
        readTimeout: 120000,
        header: { 'User-Agent': 'Mozilla/5.0 (Linux; HarmonyOS) Melune/2.9' }
      });
      if (response.responseCode !== 200 && response.responseCode !== 206) {
        throw new Error(`下载失败（HTTP ${response.responseCode}）`);
      }
      const data = response.result as ArrayBuffer;
      if (data === null || data === undefined || data.byteLength < 2048) {
        throw new Error('下载到的音频数据为空');
      }
      const file = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, data);
      fs.closeSync(file);
      return target;
    } finally {
      httpRequest.destroy();
    }
  }

  /** 流式下载：边收边写，返回是否成功（失败由调用方决定要不要退回整包） */
  async streamToFile(url: string, target: string, headers?: Record<string, string>): Promise<boolean> {
    const req = http.createHttp();
    let file: fs.File | undefined = undefined;
    let total = 0;
    try {
      file = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      const fd: number = file.fd;
      req.on('dataReceive', (chunk: ArrayBuffer) => {
        if (chunk !== null && chunk !== undefined && chunk.byteLength > 0) {
          fs.writeSync(fd, chunk);
          total += chunk.byteLength;
        }
      });
      const header: Record<string, string> = { 'User-Agent': 'Mozilla/5.0 (Linux; HarmonyOS) Melune/2.9' };
      if (headers !== undefined) {
        for (const k of Object.keys(headers)) {
          header[k] = headers[k];
        }
      }
      const code: number = await req.requestInStream(url, {
        method: http.RequestMethod.GET,
        connectTimeout: 20000,
        readTimeout: 120000,
        header: header
      });
      if (code !== 200 && code !== 206) {
        return false;
      }
      return total > 2048;
    } catch (e) {
      return false;
    } finally {
      if (file !== undefined) {
        fs.closeSync(file);
      }
      req.off('dataReceive');
      req.destroy();
    }
  }

  /** 下载脉冲响应文件并缓存，返回本地路径 */
  async resolveImpulse(url: string): Promise<string> {
    const u = url.trim();
    if (u.length === 0) {
      throw new Error('音效文件地址为空');
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      return u;
    }
    const target = `${this.cacheDir}/ir_${this.hash(u)}${this.extOf(u)}`;
    try {
      if (fs.accessSync(target)) {
        const size = fs.statSync(target).size;
        if (size > 1024) {
          return target;
        }
      }
    } catch (error) {
      // 需要下载
    }
    const httpRequest = http.createHttp();
    try {
      const response = await httpRequest.request(u, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 20000,
        readTimeout: 60000,
        header: { 'User-Agent': 'Mozilla/5.0 (Linux; HarmonyOS) Melune/2.9' }
      });
      if (response.responseCode !== 200 && response.responseCode !== 206) {
        throw new Error(`音效文件下载失败（HTTP ${response.responseCode}）`);
      }
      const data = response.result as ArrayBuffer;
      if (data === null || data === undefined || data.byteLength < 1024) {
        throw new Error('音效文件下载内容为空');
      }
      const file = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, data);
      fs.closeSync(file);
      return target;
    } finally {
      httpRequest.destroy();
    }
  }

  setSpatial(id: string, name: string, source: string, path: string): void {
    this.spatial = { id: id, name: name, source: source, path: path };
  }

  /**
   * 从在线列表下载下来的音效也存进「已下载」库：
   * 之前只落在 cacheDir，用户永远在「已下载」里看不到自己下过什么。
   */
  storeImpulse(resolvedPath: string, displayName: string): string {
    if (resolvedPath.length === 0) {
      return resolvedPath;
    }
    if (resolvedPath.startsWith(this.storeDir)) {
      return resolvedPath;
    }
    let ext = this.extOf(resolvedPath);
    if (ext.length === 0) {
      ext = '.wav';
    }
    const base = displayName.trim().length > 0 ? displayName.trim() : `音效_${this.hash(resolvedPath)}`;
    const safe = base.replace(/[\\/:*?"<>|]/g, '_');
    const target = `${this.storeDir}/${safe}${ext}`;
    try {
      if (fs.accessSync(target) && fs.statSync(target).size > 1024) {
        return target;
      }
    } catch (error) {
      // 还没存过，继续拷
    }
    try {
      return this.copyIntoStore(resolvedPath, `${safe}${ext}`);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'store impulse failed');
      return resolvedPath;
    }
  }

  /** 老版本只在缓存里留过音效：首次打开列表时顺手补进库，免得用户以为丢了 */
  adoptActive(): void {
    const spatial = this.spatial;
    if (spatial === null || spatial.path.length === 0) {
      return;
    }
    if (spatial.path.startsWith(this.storeDir)) {
      return;
    }
    try {
      if (!fs.accessSync(spatial.path)) {
        return;
      }
    } catch (error) {
      return;
    }
    const stored = this.storeImpulse(spatial.path, spatial.name);
    if (stored !== spatial.path) {
      this.spatial = { id: stored, name: spatial.name, source: spatial.source, path: stored };
    }
  }

  clearSpatial(): void {
    this.spatial = null;
  }

  private hash(text: string): string {
    let h = 2166136261;
    for (let i = 0; i < text.length; i++) {
      h ^= text.charCodeAt(i);
      h = (h * 16777619) >>> 0;
    }
    return h.toString(16);
  }

  /** 从 URL 猜扩展名：解码器/解封装器靠扩展名和内容一起嗅探，带上更稳 */
  private extOf(url: string): string {
    const path = url.split('?')[0].split('#')[0];
    const dot = path.lastIndexOf('.');
    if (dot < 0) {
      return '';
    }
    const ext = path.substring(dot + 1).toLowerCase();
    if (ext.length === 0 || ext.length > 5) {
      return '';
    }
    for (let i = 0; i < ext.length; i++) {
      const c = ext.charCodeAt(i);
      const ok = (c >= 97 && c <= 122) || (c >= 48 && c <= 57);
      if (!ok) {
        return '';
      }
    }
    return `.${ext}`;
  }

  // ---------------------------------------------------------- 本地音效库

  listLocal(): LocalEffectItem[] {
    const items: LocalEffectItem[] = [];
    try {
      const names = fs.listFileSync(this.storeDir);
      for (const name of names) {
        const full = `${this.storeDir}/${name}`;
        let size = 0;
        let mtime = Date.now();
        try {
          const st = fs.statSync(full);
          size = st.size;
          mtime = st.mtime * 1000;
        } catch (error) {
          continue;
        }
        if (size <= 0) {
          continue;
        }
        items.push({
          id: full,
          name: name.replace(/\.[^.]+$/, ''),
          source: 'local',
          sizeBytes: size,
          addedAt: mtime
        });
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'listLocal failed');
    }
    items.sort((a: LocalEffectItem, b: LocalEffectItem) => b.addedAt - a.addedAt);
    return items;
  }

  copyIntoStore(srcPath: string, displayName: string): string {
    this.ensureDir(this.storeDir);
    const safe = displayName.replace(/[\\/:*?"<>|]/g, '_');
    const target = `${this.storeDir}/${safe}`;
    const input = fs.openSync(srcPath, fs.OpenMode.READ_ONLY);
    const output = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      const buffer = new ArrayBuffer(256 * 1024);
      let read = fs.readSync(input.fd, buffer);
      while (read > 0) {
        fs.writeSync(output.fd, buffer, { length: read });
        read = fs.readSync(input.fd, buffer);
      }
    } finally {
      fs.closeSync(input);
      fs.closeSync(output);
    }
    return target;
  }

  deleteLocal(path: string): boolean {
    try {
      fs.unlinkSync(path);
      if (this.spatial !== null && this.spatial.path === path) {
        this.spatial = null;
      }
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'delete local fx failed %{public}d', err.code);
      return false;
    }
  }

  cachePath(key: string): string {
    this.ensureDir(this.cacheDir);
    return `${this.cacheDir}/${key}`;
  }

  /** 这份成品是不是已经补完整首（native 补齐跑完会留一个 .full 戳） */
  isFilled(dstPath: string): boolean {
    if (dstPath.length === 0) {
      return false;
    }
    try {
      // 戳和文件都要在：文件被清理（切歌 / 淡回原声时误删）后戳可能还留着
      if (!fs.accessSync(dstPath)) {
        return false;
      }
      return fs.accessSync(`${dstPath}.full`);
    } catch (error) {
      return false;
    }
  }

  /** 前端兜底补齐跑完时也留同一个戳，保持「已填满」这一判断只有一处来源 */
  markFilled(dstPath: string): void {
    if (dstPath.length === 0) {
      return;
    }
    try {
      const file = fs.openSync(`${dstPath}.full`, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, '1');
      fs.closeSync(file);
    } catch (error) {
      // 留不下戳不影响播放，只是兜底换源会保守一点
    }
  }

  removeQuiet(path: string): void {
    if (path.length === 0) {
      return;
    }
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (error) {
      // 忽略：可能还被播放器占用
    }
    // 补齐跑完留下的戳跟着成品一起清，别在缓存目录里堆垃圾
    try {
      const stamp = `${path}.full`;
      if (fs.accessSync(stamp)) {
        fs.unlinkSync(stamp);
      }
    } catch (error) {
      // 忽略
    }
  }
}
