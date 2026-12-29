import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'EchoLocalAudio';

/** 封面/歌词都走同源虚拟源，Web 侧 <img> 直接能加载（file:// 在 ArkWeb 里跨源会被拦） */
const MEDIA_ORIGIN: string = 'https://melune.local/__melune/media?p=';

/**
 * 本地音乐：鸿蒙侧的目录选择与扫描。
 *
 * 与 Android 的区别（决定了这里的实现方式）：
 *   HarmonyOS 没有 MediaStore 那种"全盘音频索引"，也没有 READ_MEDIA_AUDIO 这种一把钥匙，
 *   应用只能读用户通过文件选择器**亲手授权**的目录/文件。
 *   所以 pickLocalAudioFolder 走 DocumentViewPicker 的目录选择模式，
 *   拿回来的 URI（file://docs/...）自带读权限，扫描和播放都基于这个 URI 做，不再需要额外申请权限。
 *
 * 性能（406 首要能在几秒内扫完，二次扫描近乎瞬时）：
 *   1. 走目录树时只 listFile + stat，不碰媒体解码；先把文件清单收齐再并行取元数据；
 *   2. 5 条并行通道，每条复用一个 AVMetadataExtractor（创建 extractor 是主要开销）；
 *   3. 每首的元数据按 path+size+mtime 落盘缓存，文件没变就不再解码；
 *   4. 每 24 首让出一次事件循环，扫描期间界面不卡。
 *
 * 封面：AVMetadataExtractor.fetchAlbumCover 取出内嵌封面，压成 480px JPEG 存到
 *   filesDir/local_covers/<hash>.jpg，回给 Web 一个同源 URL。
 * 歌词：先找同名 .lrc（大小写都试、含 Lyrics 子目录），没有再解析内嵌歌词
 *   （MP3 ID3v2 USLT / FLAC VORBIS_COMMENT LYRICS / MP4 ©lyr）。
 */

interface AudioTrackPayload {
  id: string;
  contentUri: string;
  title: string;
  artist: string;
  album: string;
  duration: number;
  sizeBytes: number;
  fileName: string;
  folder: string;
  relativePath: string;
  mimeType: string;
  format: string;
  dateAdded: number;
  coverUrl: string;
  coverFilePath: string;
  hasLyrics: boolean;
}

interface FolderPayload {
  name: string;
  path: string;
  count: number;
}

/** 元数据缓存：文件没变就不用再解码 */
interface CacheEntry {
  s: number;
  m: number;
  t: string;
  a: string;
  al: string;
  d: number;
  c: string;
  l: boolean;
}

/** 落盘的缓存文件结构 */
interface CacheFile {
  v: number;
  e: Record<string, CacheEntry>;
}

const AUDIO_EXT: string[] = [
  'mp3', 'flac', 'm4a', 'aac', 'wav', 'ogg', 'oga', 'opus', 'ape',
  'wma', 'dsf', 'dff', 'mka', 'amr', 'm4b', 'mp4', '3gp'
];

const AUDIO_SUFFIX_FILTERS: string[] = [
  '.mp3', '.flac', '.m4a', '.aac', '.wav', '.ogg', '.oga', '.opus',
  '.ape', '.wma', '.dsf', '.dff', '.mka', '.amr', '.m4b'
];

const MAX_TRACKS: number = 6000;
const MAX_DEPTH: number = 12;
/** 并行通道数：文件系统与解码器都吃得消，再高收益就衰减了 */
const LANES: number = 8;
const CACHE_FILE: string = 'local_scan_cache.json';
/** 记一次扫过的根目录：前端有时不带 safTreeUris（比如本地库快照恢复了但自定义目录丢了），
 *  这时用这里记下的目录兜底，避免"扫出 0 首" */
const ROOTS_FILE: string = 'local_audio_roots.json';
const CACHE_VERSION: number = 4;

export class LocalAudioHandler {
  private context: common.UIAbilityContext | null = null;
  private cache: Record<string, CacheEntry> = {};
  private cacheLoaded: boolean = false;
  /** 正在跑的扫描：重入时直接复用，避免并行写缓存/封面 */
  private activeScan: Promise<string> | null = null;

  attach(context: common.UIAbilityContext): void {
    this.context = context;
  }

  // ------------------------------------------------------------------ 选择器

  /** 选目录：返回 treeUri（同时塞进 path，前端两套字段都认） */
  async pickFolder(): Promise<string> {
    const ctx = this.context;
    if (ctx === null) {
      return JSON.stringify({ cancelled: true });
    }
    try {
      const viewPicker = new picker.DocumentViewPicker(ctx);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris: string[] = await viewPicker.select(options);
      if (uris === undefined || uris.length === 0) {
        return JSON.stringify({ cancelled: true });
      }
      const uri: string = uris[0];
      hilog.info(DOMAIN, TAG, 'pick folder uri=%{public}s', uri);
      // 选择器给的授权默认只在本次进程会话有效，必须落成持久授权，
      // 否则重启应用后同一目录 listFile 会报 13900001 Operation not permitted。
      await this.persist(uri);
      this.rememberRoot(uri);
      return JSON.stringify({
        cancelled: false,
        treeUri: uri,
        path: uri,
        label: this.labelOf(uri)
      });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'pick folder failed: %{public}s', JSON.stringify(error));
      return JSON.stringify({ cancelled: true });
    }
  }

  /** 选文件（多选音频），返回 URI 列表 */
  async pickFiles(): Promise<string> {
    const ctx = this.context;
    if (ctx === null) {
      return JSON.stringify({ cancelled: true, paths: [] });
    }
    try {
      const viewPicker = new picker.DocumentViewPicker(ctx);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 200;
      options.fileSuffixFilters = AUDIO_SUFFIX_FILTERS;
      const uris: string[] = await viewPicker.select(options);
      if (uris === undefined || uris.length === 0) {
        return JSON.stringify({ cancelled: true, paths: uris === undefined ? [] : uris });
      }
      hilog.info(DOMAIN, TAG, 'pick files count=%{public}d first=%{public}s', uris.length, uris[0]);
      for (const one of uris) {
        await this.persist(one);
      }
      return JSON.stringify({ cancelled: false, paths: uris });
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'pick files failed: %{public}s', JSON.stringify(error));
      return JSON.stringify({ cancelled: true, paths: [] });
    }
  }

  // -------------------------------------------------------------------- 扫描

  /**
   * 扫描本地音频。
   * options.safTreeUris / treeUri / includeFolders 任意一个带目录 URI 都行，
   * 前端「选目录」后把 treeUri 塞进 safTreeUris 调这里。
   */
  async scan(options: Record<string, Object>): Promise<string> {
    // 同一时刻只跑一次：前端「进页面自动扫」+「用户点扫描」会叠在一起，
    // 两次并行写缓存/封面会互相踩，第二次还会白跑一遍解码
    const running = this.activeScan;
    if (running !== null) {
      return running;
    }
    const job: Promise<string> = this.runScan(options);
    this.activeScan = job;
    try {
      return await job;
    } finally {
      this.activeScan = null;
    }
  }

  private async runScan(options: Record<string, Object>): Promise<string> {
    const startedAt: number = Date.now();
    const roots: string[] = [];
    this.collectUris(options['safTreeUris'], roots);
    this.collectUris(options['includeFolders'], roots);
    const single: Object | undefined = options['treeUri'];
    if (single !== undefined && single !== null) {
      const clean: string = single.toString().trim();
      if (clean.length > 0) {
        roots.push(clean);
      }
    }
    // 前端没带目录时就退回"上次扫过的目录"，否则会扫出 0 首
    if (roots.length === 0) {
      const saved: string[] = this.loadRoots();
      for (const one of saved) {
        roots.push(one);
      }
    }
    // 去重：同一目录重复添加、父目录与子目录同时授权，都会把同一首歌收两遍
    const effective: string[] = this.dedupeRoots(roots);
    roots.length = 0;
    for (const one of effective) {
      roots.push(one);
    }
    // 文件级去重表：不同 URI 写法（末尾斜杠、父子目录）落到同一真实路径只算一首
    this.scanSeen = new Set<string>();
    this.loadCache();

    // 第一步：只走目录树收文件清单（不做解码，快）
    const files: string[] = [];
    const folderCounts: Map<string, number> = new Map<string, number>();
    for (const root of roots) {
      if (files.length >= MAX_TRACKS) {
        break;
      }
      // 启动后重新激活之前持久化的授权（否则读目录会被 SELinux 拒）
      await this.activate(root);
      await this.walk(root, this.labelOf(root), files, folderCounts, 0);
    }
    const listedAt: number = Date.now();

    // 第二步：并行取元数据（命中的走缓存，不解码）
    const results: (AudioTrackPayload | null)[] = [];
    for (let i: number = 0; i < files.length; i++) {
      results.push(null);
    }
    const cursor: Cursor = { value: 0 };
    const laneCount: number = Math.min(LANES, files.length);
    const jobs: Promise<void>[] = [];
    for (let lane: number = 0; lane < laneCount; lane++) {
      jobs.push(this.drain(files, results, cursor));
    }
    await Promise.all(jobs);
    const scannedAt: number = Date.now();

    const tracks: AudioTrackPayload[] = [];
    for (let i: number = 0; i < results.length; i++) {
      const one = results[i];
      if (one !== null) {
        tracks.push(one);
      }
    }
    const folders: FolderPayload[] = [];
    folderCounts.forEach((count: number, path: string) => {
      folders.push({ name: this.labelOf(this.toUri(path)), path: this.toUri(path), count: count });
    });
    this.saveCache();
    if (tracks.length > 0) {
      this.saveRoots(roots);
    }
    hilog.error(DOMAIN, TAG, 'scan done roots=%{public}d files=%{public}d tracks=%{public}d list=%{public}dms meta=%{public}dms',
      roots.length, files.length, tracks.length, listedAt - startedAt, scannedAt - listedAt);
    this.diag(`scan files=${files.length} tracks=${tracks.length} listMs=${listedAt - startedAt} metaMs=${scannedAt - listedAt}`);
    return JSON.stringify({
      granted: true,
      tracks: tracks,
      total: tracks.length,
      folders: folders
    });
  }

  /** 目录去重：同路径重复、末尾斜杠不同、子目录被父目录覆盖的都只留一个 */
  private dedupeRoots(roots: string[]): string[] {
    const keys: string[] = [];
    const list: string[] = [];
    for (const one of roots) {
      const key: string = this.toPath(one).replace(/\/+$/, '');
      if (key.length === 0 || keys.includes(key)) {
        continue;
      }
      keys.push(key);
      list.push(one);
    }
    const out: string[] = [];
    for (let i: number = 0; i < list.length; i++) {
      const key: string = keys[i];
      let nested: boolean = false;
      for (let j: number = 0; j < keys.length; j++) {
        if (i === j) {
          continue;
        }
        const other: string = keys[j];
        if (key.length > other.length && key.startsWith(`${other}/`)) {
          nested = true;
          break;
        }
      }
      if (!nested) {
        out.push(list[i]);
      }
    }
    return out;
  }

  /** 文件级去重表：不同 URI 写法（末尾斜杠、父子目录）落到同一真实路径只算一首 */
  private scanSeen: Set<string> = new Set<string>();

  /** 云盘上传用：只回目录名与数量，不读元数据 */
  async scanFolderPaths(options: Record<string, Object>): Promise<string> {
    const roots: string[] = [];
    this.collectUris(options['treeUri'], roots);
    this.collectUris(options['safTreeUris'], roots);
    const effective: string[] = this.dedupeRoots(roots);
    roots.length = 0;
    for (const one of effective) {
      roots.push(one);
    }
    this.scanSeen = new Set<string>();
    const files: string[] = [];
    const folderCounts: Map<string, number> = new Map<string, number>();
    for (const root of roots) {
      await this.activate(root);
      await this.walk(root, this.labelOf(root), files, folderCounts, 0);
    }
    const folders: FolderPayload[] = [];
    folderCounts.forEach((count: number, path: string) => {
      folders.push({ name: this.labelOf(this.toUri(path)), path: this.toUri(path), count: count });
    });
    return JSON.stringify({ folders: folders });
  }

  /** 单通道：不断从共享游标里领文件，直到领完 */
  private async drain(files: string[], results: (AudioTrackPayload | null)[],
    cursor: Cursor): Promise<void> {
    let used: number = 0;
    while (true) {
      const index: number = cursor.value;
      if (index >= files.length) {
        return;
      }
      cursor.value = index + 1;
      const filePath: string = files[index];
      const track: AudioTrackPayload | null = await this.trackFor(filePath);
      results[index] = track;
      used++;
      // 每 24 首让出一次事件循环，避免扫描期间 UI 卡住
      if (used % 24 === 0) {
        await this.yieldOnce();
      }
    }
  }

  private async yieldOnce(): Promise<void> {
    await new Promise<void>((resolve: (value: void) => void) => {
      setTimeout(() => {
        resolve();
      }, 0);
    });
  }

  private collectUris(raw: Object | undefined, out: string[]): void {
    if (raw === undefined || raw === null) {
      return;
    }
    // 桥接过来的数组是 JSON 解析结果，直接按 Array 迭代最稳
    if (raw instanceof Array) {
      const list = raw as Object[];
      for (const item of list) {
        this.pushUri(item, out);
      }
      return;
    }
    // 兼容 { uri: '...' } / { path: '...' } 这种对象形态
    const text: string = this.safeJson(raw);
    if (text.startsWith('{') && text.endsWith('}')) {
      try {
        const obj = JSON.parse(text) as Record<string, Object>;
        const uriValue: Object | undefined = obj['uri'] ?? obj['path'] ?? obj['treeUri'];
        if (uriValue !== undefined && uriValue !== null) {
          this.pushUri(uriValue, out);
          return;
        }
      } catch (error) {
        // 落到单值处理
      }
    }
    this.pushUri(raw, out);
  }

  private pushUri(item: Object, out: string[]): void {
    if (item === undefined || item === null) {
      return;
    }
    let text: string = '';
    if (typeof item === 'string') {
      text = item as string;
    } else {
      text = this.safeJson(item);
      if (text.startsWith('{')) {
        try {
          const obj = JSON.parse(text) as Record<string, Object>;
          const uriValue: Object | undefined = obj['uri'] ?? obj['path'] ?? obj['treeUri'];
          text = uriValue === undefined || uriValue === null ? '' : uriValue.toString();
        } catch (error) {
          text = '';
        }
      }
    }
    const clean: string = text.trim();
    if (clean.length > 0) {
      out.push(clean);
    }
  }

  private safeJson(value: Object): string {
    try {
      return JSON.stringify(value);
    } catch (error) {
      return '';
    }
  }

  private diag(line: string): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    try {
      const file = fs.openSync(`${ctx.filesDir}/local_audio_diag.txt`,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(file.fd, `${line}\n`);
      fs.closeSync(file);
    } catch (error) {
      // 诊断文件写不进去也不影响主流程
    }
  }

  /** 把选择器给的临时授权落成持久授权（ohos.permission.FILE_ACCESS_PERSIST，normal 级） */
  private async persist(uri: string): Promise<void> {
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE
      };
      const policies: fileShare.PolicyInfo[] = [policy];
      await fileShare.persistPermission(policies);
      this.diag(`persist OK uri=${uri}`);
      hilog.info(DOMAIN, TAG, 'persistPermission ok %{public}s', uri);
    } catch (error) {
      const err = error as BusinessError;
      this.diag(`persist FAILED code=${err.code} msg=${err.message} uri=${uri}`);
      hilog.error(DOMAIN, TAG, 'persistPermission failed %{public}s', JSON.stringify(error));
    }
  }

  /** 激活已持久化的授权（每次冷启动后读目录前必须做一次） */
  private async activate(uri: string): Promise<void> {
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE
      };
      const policies: fileShare.PolicyInfo[] = [policy];
      await fileShare.activatePermission(policies);
      this.diag(`activate OK uri=${uri}`);
    } catch (error) {
      const err = error as BusinessError;
      this.diag(`activate FAILED code=${err.code} msg=${err.message} uri=${uri}`);
    }
  }

  /** 只收清单：目录里的音频文件全路径 + 每个目录的曲目数 */
  private async walk(dirUri: string, rootLabel: string, files: string[],
    folderCounts: Map<string, number>, depth: number): Promise<void> {
    if (depth > MAX_DEPTH || files.length >= MAX_TRACKS) {
      return;
    }
    // 关键：listFile 不认 file://docs/... 这种文档 URI（13900002），
    // 必须先用 FileUri 换成真实路径 /storage/Users/currentUser/xxx 才能列目录。
    const dirPath: string = this.toPath(dirUri);
    let entries: string[] | null = null;
    try {
      entries = await fs.listFile(dirPath);
    } catch (error) {
      const err = error as BusinessError;
      this.diag(`walk listFile FAILED code=${err.code} msg=${err.message}`);
      hilog.error(DOMAIN, TAG, 'listFile failed depth=%{public}d path=%{public}s err=%{public}s',
        depth, dirPath, JSON.stringify(error));
      // 授权丢了就现补一次：重新持久化 + 激活，再试一次
      if (err.code === 13900001) {
        await this.persist(dirUri);
        await this.activate(dirUri);
        try {
          entries = await fs.listFile(dirPath);
          this.diag(`walk listFile RETRY OK path=${dirPath} count=${entries.length}`);
        } catch (retryError) {
          const retryErr = retryError as BusinessError;
          this.diag(`walk listFile RETRY FAILED code=${retryErr.code} msg=${retryErr.message}`);
        }
      }
    }
    if (entries === null) {
      return;
    }
    let count: number = 0;
    for (const name of entries) {
      const childPath: string = dirPath.endsWith('/') ? dirPath + name : `${dirPath}/${name}`;
      let isDir: boolean = false;
      try {
        isDir = fs.statSync(childPath).isDirectory();
      } catch (error) {
        continue;
      }
      if (isDir) {
        await this.walk(this.toUri(childPath), name, files, folderCounts, depth + 1);
        continue;
      }
      if (!this.isAudioFile(name)) {
        continue;
      }
      if (this.scanSeen.has(childPath)) {
        // 同一首歌被两条授权路径收过，只收一次
        continue;
      }
      this.scanSeen.add(childPath);
      files.push(childPath);
      count++;
      if (files.length >= MAX_TRACKS) {
        break;
      }
    }
    if (count > 0) {
      folderCounts.set(dirPath, count);
    }
    // 顶层目录名兜底：空壳根目录也让它出现在文件夹列表里
    if (depth === 0 && count === 0 && !folderCounts.has(dirPath)) {
      folderCounts.set(dirPath, 0);
    }
  }

  /** 文档 URI → 真实路径；已经是路径就原样返回 */
  private toPath(target: string): string {
    if (!target.startsWith('file://')) {
      return target;
    }
    try {
      const mapped: string = new fileUri.FileUri(target).path;
      if (mapped !== undefined && mapped.length > 0) {
        return mapped;
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'FileUri parse failed: %{public}s', JSON.stringify(error));
    }
    return target.replace(/^file:\/\//, '');
  }

  /** 真实路径 → file:// URI（前端 isLocalAudioUri 认这个前缀） */
  private toUri(path: string): string {
    if (path.startsWith('file://')) {
      return path;
    }
    return `file://${path}`;
  }

  // -------------------------------------------------------------- 单首元数据

  private async trackFor(filePath: string): Promise<AudioTrackPayload | null> {
    let sizeBytes: number = 0;
    let mtime: number = 0;
    try {
      const stat = fs.statSync(filePath);
      sizeBytes = stat.size;
      mtime = stat.mtime;
    } catch (error) {
      return null;
    }
    const fileName: string = this.baseName(filePath);
    const ext: string = this.extOf(fileName);
    const folderName: string = this.labelOf(this.toUri(this.dirOf(filePath)));
    const fileUri: string = this.toUri(filePath);
    const id: string = `local:${this.hash(fileUri)}`;
    // 外挂封面（下载时顺手存的 <歌名>.jpg / cover.jpg）：内嵌图缺失时的唯一来源
    const sidecar: string = this.findSidecarCover(filePath);

    // 缓存命中：文件没变（大小一致、mtime 差 2s 内）直接复用上次的结果
    const cached: CacheEntry | undefined = this.cache[filePath];
    if (cached !== undefined && cached.s === sizeBytes && Math.abs(cached.m - mtime) <= 2) {
      let cachedCover: string = cached.c;
      if (cachedCover.length === 0 && sidecar.length > 0) {
        cachedCover = await this.coverFromSidecar(sidecar, id);
        if (cachedCover.length > 0) {
          // 补上封面后写回缓存，下次不必再解码
          cached.c = cachedCover;
        }
      }
      return this.payloadOf(id, fileUri, fileName, folderName, ext, sizeBytes,
        mtime * 1000, cached.t, cached.a, cached.al, cached.d, cachedCover, cached.l);
    }

    let title: string = this.stripExt(fileName);
    let artist: string = '';
    let album: string = '';
    let duration: number = 0;
    let coverPath: string = '';
    let fd: number = -1;
    let extractor: media.AVMetadataExtractor | null = null;
    try {
      const file = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
      fd = file.fd;
      // 注意：提取器必须"一首一个"，复用同一个实例在切换 fd 后
      // 会返回上一首的元数据与封面（出现"歌名和封面串台"），这是实测踩过的坑。
      extractor = await media.createAVMetadataExtractor();
      extractor.fdSrc = { fd: fd };
      const meta: media.AVMetadata = await extractor.fetchMetadata();
      if (meta.title !== undefined && meta.title.length > 0) {
        title = meta.title;
      }
      if (meta.artist !== undefined && meta.artist.length > 0) {
        artist = meta.artist;
      }
      if (meta.album !== undefined && meta.album.length > 0) {
        album = meta.album;
      }
      if (meta.duration !== undefined && meta.duration.length > 0) {
        // AVMetadata 给的 duration 是毫秒字符串，插件列表按秒格式化，这里换成秒
        const parsed: number = Number.parseInt(meta.duration, 10);
        if (!Number.isNaN(parsed)) {
          duration = Math.round(parsed / 1000);
        }
      }
      coverPath = await this.saveCover(extractor, id);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'metadata failed file=%{public}s err=%{public}s', fileName, JSON.stringify(error));
    } finally {
      if (extractor !== null) {
        try {
          await extractor.release();
        } catch (error) {
          // 忽略
        }
      }
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (error) {
          // 忽略
        }
      }
    }
    if (coverPath.length === 0 && sidecar.length > 0) {
      coverPath = await this.coverFromSidecar(sidecar, id);
    }

    const hasLyrics: boolean = this.hasSidecarLyric(filePath);
    this.cache[filePath] = {
      s: sizeBytes, m: mtime, t: title, a: artist, al: album, d: duration, c: coverPath, l: hasLyrics
    };
    return this.payloadOf(id, fileUri, fileName, folderName, ext, sizeBytes, mtime * 1000,
      title, artist, album, duration, coverPath, hasLyrics);
  }

  /** 同目录外挂封面：<歌名>.jpg / <歌名>.cover.jpg / <歌名>-cover.jpg / cover.* / folder.* */
  private findSidecarCover(filePath: string): string {
    const dir: string = this.dirOf(filePath);
    const base: string = this.stripExt(this.baseName(filePath));
    const exts: string[] = ['jpg', 'jpeg', 'png', 'webp'];
    const stems: string[] = [`${base}`, `${base}.cover`, `${base}-cover`, `${base}_cover`,
      'cover', 'folder', 'front', 'album'];
    for (const stem of stems) {
      for (const ext of exts) {
        const candidate: string = `${dir}/${stem}.${ext}`;
        try {
          if (fs.accessSync(candidate)) {
            return candidate;
          }
        } catch (error) {
          // 继续找下一个
        }
      }
    }
    return '';
  }

  /** 外挂封面 → 480px JPEG 落盘（返回本地封面文件路径，失败回空串） */
  private async coverFromSidecar(sidecarPath: string, id: string): Promise<string> {
    const ctx = this.context;
    if (ctx === null) {
      return '';
    }
    let pixel: image.PixelMap | null = null;
    try {
      const source: image.ImageSource = image.createImageSource(sidecarPath);
      const info: image.ImageInfo = await source.getImageInfo();
      let targetWidth: number = info.size.width;
      let targetHeight: number = info.size.height;
      const longSide: number = Math.max(targetWidth, targetHeight);
      if (longSide > 480 && longSide > 0) {
        const ratio: number = 480 / longSide;
        targetWidth = Math.max(1, Math.round(targetWidth * ratio));
        targetHeight = Math.max(1, Math.round(targetHeight * ratio));
      }
      const decoding: image.DecodingOptions = {
        desiredSize: { width: targetWidth, height: targetHeight }
      };
      pixel = await source.createPixelMap(decoding);
      const packer: image.ImagePacker = image.createImagePacker();
      const packing: image.PackingOption = { format: 'image/jpeg', quality: 82 };
      const buffer: ArrayBuffer = await packer.packing(pixel, packing);
      await packer.release();
      try {
        await pixel.release();
      } catch (error) {
        // 忽略
      }
      pixel = null;
      const dir: string = `${ctx.filesDir}/local_covers`;
      try {
        fs.mkdirSync(dir);
      } catch (error) {
        // 已存在
      }
      const coverFile: string = `${dir}/${id.replace('local:', '')}.jpg`;
      const out = fs.openSync(coverFile, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(out.fd, buffer);
      } finally {
        fs.closeSync(out);
      }
      return coverFile;
    } catch (error) {
      if (pixel !== null) {
        try {
          await pixel.release();
        } catch (error2) {
          // 忽略
        }
      }
      hilog.warn(DOMAIN, TAG, 'sidecar cover failed %{public}s', JSON.stringify(error));
      return '';
    }
  }

  private payloadOf(id: string, fileUri: string, fileName: string, folderName: string, ext: string,
    sizeBytes: number, dateAdded: number, title: string, artist: string, album: string,
    duration: number, coverPath: string, hasLyrics: boolean): AudioTrackPayload {
    return {
      id: id,
      contentUri: fileUri,
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      sizeBytes: sizeBytes,
      fileName: fileName,
      folder: folderName,
      relativePath: fileName,
      mimeType: `audio/${ext}`,
      format: ext,
      dateAdded: dateAdded,
      coverUrl: coverPath.length > 0 ? `${MEDIA_ORIGIN}${encodeURIComponent(coverPath)}` : '',
      coverFilePath: coverPath,
      hasLyrics: hasLyrics
    };
  }

  /** 内嵌封面 → 480px JPEG 落盘，返回文件绝对路径（失败回空串） */
  private async saveCover(extractor: media.AVMetadataExtractor, id: string): Promise<string> {
    const ctx = this.context;
    if (ctx === null) {
      return '';
    }
    try {
      const pixel: image.PixelMap = await extractor.fetchAlbumCover();
      if (pixel === undefined || pixel === null) {
        return '';
      }
      const info: image.ImageInfo = await pixel.getImageInfo();
      const longSide: number = Math.max(info.size.width, info.size.height);
      if (longSide > 480 && longSide > 0) {
        const ratio: number = 480 / longSide;
        await pixel.scale(ratio, ratio);
      }
      const packer: image.ImagePacker = image.createImagePacker();
      const option: image.PackingOption = { format: 'image/jpeg', quality: 82 };
      const buffer: ArrayBuffer = await packer.packing(pixel, option);
      await packer.release();
      try {
        await pixel.release();
      } catch (error) {
        // 忽略
      }
      const dir: string = `${ctx.filesDir}/local_covers`;
      try {
        fs.mkdirSync(dir);
      } catch (error) {
        // 已存在
      }
      const coverFile: string = `${dir}/${id.replace('local:', '')}.jpg`;
      const out = fs.openSync(coverFile, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(out.fd, buffer);
      fs.closeSync(out.fd);
      return coverFile;
    } catch (error) {
      // 没有内嵌封面是最常见情况，不刷日志
      return '';
    }
  }

  // -------------------------------------------------------------------- 歌词

  /** 读歌词：先同名 .lrc（各种大小写 + Lyrics 子目录），再解析内嵌歌词 */
  async readLyrics(options: Record<string, Object>): Promise<string> {
    const raw: Object | undefined = options['contentUri'] !== undefined
      ? options['contentUri'] : options['filePath'];
    if (raw === undefined || raw === null) {
      return JSON.stringify({ found: false, lyrics: '', source: 'none' });
    }
    const uri: string = raw.toString().trim();
    if (uri.length === 0) {
      return JSON.stringify({ found: false, lyrics: '', source: 'none' });
    }
    const filePath: string = this.toPath(uri);
    const sidecar: string = this.readSidecarLyric(filePath);
    if (sidecar.length > 0) {
      this.diag(`lyric sidecar len=${sidecar.length} file=${this.baseName(filePath)}`);
      return JSON.stringify({ found: true, lyrics: sidecar, source: 'sidecar' });
    }
    const embedded: string = this.readEmbeddedLyric(filePath);
    if (embedded.length > 0) {
      this.diag(`lyric embedded len=${embedded.length} file=${this.baseName(filePath)}`);
      return JSON.stringify({ found: true, lyrics: embedded, source: 'embedded' });
    }
    this.diag(`lyric none file=${this.baseName(filePath)}`);
    return JSON.stringify({ found: false, lyrics: '', source: 'none' });
  }

  private sidecarCandidates(filePath: string): string[] {
    const dir: string = this.dirOf(filePath);
    const base: string = this.stripExt(this.baseName(filePath));
    const out: string[] = [
      `${dir}/${base}.lrc`, `${dir}/${base}.LRC`, `${dir}/${base}.Lrc`,
      `${dir}/Lyrics/${base}.lrc`, `${dir}/lyrics/${base}.lrc`,
      `${dir}/../Lyrics/${base}.lrc`
    ];
    return out;
  }

  private readSidecarLyric(filePath: string): string {
    const candidates: string[] = this.sidecarCandidates(filePath);
    for (const one of candidates) {
      try {
        const text: string = fs.readTextSync(one);
        if (text !== undefined && text.trim().length > 0) {
          return text;
        }
      } catch (error) {
        // 下一个候选
      }
    }
    return '';
  }

  private hasSidecarLyric(filePath: string): boolean {
    const candidates: string[] = this.sidecarCandidates(filePath);
    for (const one of candidates) {
      try {
        if (fs.accessSync(one)) {
          return true;
        }
      } catch (error) {
        // 下一个候选
      }
    }
    return false;
  }

  private hasEmbeddedLyric(filePath: string): boolean {
    const ext: string = this.extOf(this.baseName(filePath));
    // 只对能确定有歌词容器的格式做标记，避免扫描阶段读文件拖慢
    return ext === 'mp3' || ext === 'flac' || ext === 'm4a' || ext === 'mp4';
  }

  /** 内嵌歌词：ID3v2 USLT / VORBIS_COMMENT LYRICS / MP4 ©lyr */
  private readEmbeddedLyric(filePath: string): string {
    const ext: string = this.extOf(this.baseName(filePath));
    try {
      if (ext === 'mp3' || ext === 'wav') {
        const id3: string = this.readId3Lyric(filePath);
        if (id3.length > 0) {
          return id3;
        }
      }
      if (ext === 'flac' || ext === 'ogg' || ext === 'opus') {
        const flac: string = this.readVorbisLyric(filePath);
        if (flac.length > 0) {
          return flac;
        }
      }
      if (ext === 'm4a' || ext === 'mp4' || ext === 'm4b') {
        const mp4: string = this.readMp4Lyric(filePath);
        if (mp4.length > 0) {
          return mp4;
        }
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'embedded lyric parse failed %{public}s', JSON.stringify(error));
    }
    return '';
  }

  /** MP3：ID3v2 头 + 帧遍历，找 USLT（含 USLT:desc 变体） */
  private readId3Lyric(filePath: string): string {
    const head: Uint8Array = this.readBytes(filePath, 0, 10);
    if (head.length < 10 || head[0] !== 0x49 || head[1] !== 0x44 || head[2] !== 0x33) {
      return '';
    }
    const version: number = head[3];
    const tagSize: number = ((head[6] & 0x7f) << 21) | ((head[7] & 0x7f) << 14) |
      ((head[8] & 0x7f) << 7) | (head[9] & 0x7f);
    const limit: number = Math.min(tagSize + 10, 4 * 1024 * 1024);
    const body: Uint8Array = this.readBytes(filePath, 10, Math.max(0, limit - 10));
    let at: number = 0;
    while (at + 10 <= body.length) {
      const id: string = String.fromCharCode(body[at], body[at + 1], body[at + 2], body[at + 3]);
      if (id.charCodeAt(0) === 0) {
        break;
      }
      let frameSize: number = 0;
      if (version === 4) {
        frameSize = ((body[at + 4] & 0x7f) << 21) | ((body[at + 5] & 0x7f) << 14) |
          ((body[at + 6] & 0x7f) << 7) | (body[at + 7] & 0x7f);
      } else {
        frameSize = (body[at + 4] << 24) | (body[at + 5] << 16) | (body[at + 6] << 8) | body[at + 7];
      }
      const dataAt: number = at + 10;
      if (frameSize <= 0 || dataAt + frameSize > body.length) {
        break;
      }
      if (id === 'USLT' || id === 'ULT ') {
        const text: string = this.decodeUslt(body, dataAt, frameSize);
        if (text.length > 0) {
          return text;
        }
      }
      at = dataAt + frameSize;
    }
    return '';
  }

  /** USLT 帧体：encoding(1) + language(3) + descriptor(0 结尾) + 歌词 */
  private decodeUslt(body: Uint8Array, start: number, size: number): string {
    if (size < 5) {
      return '';
    }
    const encoding: number = body[start];
    let at: number = start + 4;
    const end: number = start + size;
    // 跳过 descriptor（按编码的字宽找 0 结尾）
    const wide: boolean = encoding === 1 || encoding === 2;
    while (at + (wide ? 2 : 1) <= end) {
      if (wide) {
        if (body[at] === 0 && body[at + 1] === 0) {
          at += 2;
          break;
        }
        at += 2;
      } else {
        if (body[at] === 0) {
          at += 1;
          break;
        }
        at += 1;
      }
    }
    if (at >= end) {
      return '';
    }
    return this.decodeText(body.subarray(at, end), encoding);
  }

  /** FLAC/OGG：VORBIS_COMMENT 里的 LYRICS / UNSYNCEDLYRICS */
  private readVorbisLyric(filePath: string): string {
    const head: Uint8Array = this.readBytes(filePath, 0, 4);
    let offset: number = 0;
    if (head.length >= 4 && head[0] === 0x66 && head[1] === 0x4c && head[2] === 0x61 && head[3] === 0x43) {
      offset = 4;
    }
    // 逐块扫前 2MB，找 type=4 的 metadata block
    const window: Uint8Array = this.readBytes(filePath, offset, 2 * 1024 * 1024);
    if (window.length < 8) {
      return '';
    }
    let at: number = 0;
    while (at + 4 <= window.length) {
      const type: number = window[at] & 0x7f;
      const length: number = (window[at + 1] << 16) | (window[at + 2] << 8) | window[at + 3];
      const bodyAt: number = at + 4;
      if (type === 4 && length > 0 && bodyAt + length <= window.length) {
        const parsed: string = this.parseVorbisComment(window, bodyAt, length);
        if (parsed.length > 0) {
          return parsed;
        }
      }
      at = bodyAt + length;
      if (offset === 4 && at > 0) {
        // FLAC 的块是顺序排列的；OGG 里没有这种结构，扫不到就直接放弃
        continue;
      }
    }
    return '';
  }

  private parseVorbisComment(buf: Uint8Array, start: number, size: number): string {
    let at: number = start;
    const end: number = start + size;
    if (at + 4 > end) {
      return '';
    }
    const vendorLen: number = buf[at] | (buf[at + 1] << 8) | (buf[at + 2] << 16) | (buf[at + 3] << 24);
    at += 4 + vendorLen;
    if (at + 4 > end) {
      return '';
    }
    const count: number = buf[at] | (buf[at + 1] << 8) | (buf[at + 2] << 16) | (buf[at + 3] << 24);
    at += 4;
    for (let i: number = 0; i < count && at + 4 <= end; i++) {
      const len: number = buf[at] | (buf[at + 1] << 8) | (buf[at + 2] << 16) | (buf[at + 3] << 24);
      at += 4;
      if (len <= 0 || at + len > end) {
        break;
      }
      const pair: string = this.decodeText(buf.subarray(at, at + len), 3);
      at += len;
      const eq: number = pair.indexOf('=');
      if (eq > 0) {
        const key: string = pair.substring(0, eq).trim().toUpperCase();
        if (key === 'LYRICS' || key === 'UNSYNCEDLYRICS' || key === 'UNSYNCED LYRICS') {
          return pair.substring(eq + 1);
        }
      }
    }
    return '';
  }

  /** MP4：在 moov 里找 ©lyr（iTunes 歌词原子） */
  private readMp4Lyric(filePath: string): string {
    const window: Uint8Array = this.readBytes(filePath, 0, 4 * 1024 * 1024);
    if (window.length < 16) {
      return '';
    }
    // ©lyr 的字节：0xA9 'l' 'y' 'r'
    for (let at: number = 0; at + 8 <= window.length; at++) {
      if (window[at] !== 0xa9 || window[at + 1] !== 0x6c || window[at + 2] !== 0x79 || window[at + 3] !== 0x72) {
        continue;
      }
      const atomSize: number = (window[at - 4] << 24) | (window[at - 3] << 16) | (window[at - 2] << 8) | window[at - 1];
      if (atomSize <= 8 || at + atomSize > window.length) {
        continue;
      }
      // 内部是 data 原子：size(4) + 'data'(4) + 4 字节版本/标志 + 4 字节语言 + 文本
      let textAt: number = at + 4 + 16;
      if (textAt < at + atomSize) {
        const text: string = this.decodeText(window.subarray(textAt, at + atomSize), 3).trim();
        if (text.length > 0) {
          return text;
        }
      }
    }
    return '';
  }

  /** 按 ID3 encoding 解码（0=ISO-8859-1/兜底 UTF-8，1=UTF-16LE，2=UTF-16BE，3=UTF-8） */
  private decodeText(bytes: Uint8Array, encoding: number): string {
    let charset: string = 'utf-8';
    if (encoding === 1) {
      charset = 'utf-16le';
    } else if (encoding === 2) {
      charset = 'utf-16be';
    }
    try {
      const decoder: util.TextDecoder = util.TextDecoder.create(charset, { ignoreBOM: true });
      let text: string = decoder.decodeToString(bytes);
      text = text.replace(/\u0000+$/g, '');
      if (encoding === 0) {
        // 老 MP3 常用 GBK 且标成 0，UTF-8 解出替换符就退到 GBK 再试一次
        if (text.indexOf('\uFFFD') >= 0) {
          try {
            const gbk: util.TextDecoder = util.TextDecoder.create('gbk', { ignoreBOM: true });
            text = gbk.decodeToString(bytes).replace(/\u0000+$/g, '');
          } catch (error) {
            // 系统没有 gbk 解码器就用 UTF-8 结果
          }
        }
      }
      return text;
    } catch (error) {
      return '';
    }
  }

  private readBytes(filePath: string, offset: number, length: number): Uint8Array {
    if (length <= 0) {
      return new Uint8Array(0);
    }
    let fd: number = -1;
    try {
      const file = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
      fd = file.fd;
      let start: number = Math.max(0, offset);
      // 没有分片读的类型导出，统一从 0 读、在内存里切片
      const span: number = start + length;
      const buffer: ArrayBuffer = new ArrayBuffer(span);
      const read: number = fs.readSync(fd, buffer);
      const view: Uint8Array = new Uint8Array(buffer);
      if (read <= 0) {
        return new Uint8Array(0);
      }
      const end: number = Math.min(read, span);
      if (start >= end) {
        return new Uint8Array(0);
      }
      return view.subarray(start, end);
    } catch (error) {
      return new Uint8Array(0);
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (error) {
          // 忽略
        }
      }
    }
  }

  // -------------------------------------------------------------------- 缓存

  /** 扫完后抽查几首：确认外挂歌词/内嵌歌词解析在真实文件上能出结果 */
  private probeLyrics(files: string[]): void {
    let checked: number = 0;
    let sidecarOk: number = 0;
    let embeddedOk: number = 0;
    for (const one of files) {
      if (checked >= 12) {
        break;
      }
      const ext: string = this.extOf(this.baseName(one));
      if (ext !== 'mp3' && ext !== 'flac' && ext !== 'm4a' && ext !== 'ogg') {
        continue;
      }
      checked++;
      const sidecar: string = this.readSidecarLyric(one);
      const embedded: string = sidecar.length > 0 ? '' : this.readEmbeddedLyric(one);
      if (sidecar.length > 0) {
        sidecarOk++;
      }
      if (embedded.length > 0) {
        embeddedOk++;
      }
      this.diag(`probe ${ext} sidecar=${sidecar.length} embedded=${embedded.length} ${this.baseName(one)}`);
    }
    this.diag(`probe done checked=${checked} sidecar=${sidecarOk} embedded=${embeddedOk}`);
  }

  /** 记住/读取扫过的根目录（持久授权仍然由 persist/activate 负责） */
  private loadRoots(): string[] {
    const ctx = this.context;
    if (ctx === null) {
      return [];
    }
    try {
      const text: string = fs.readTextSync(`${ctx.filesDir}/${ROOTS_FILE}`);
      if (text.trim().length === 0) {
        return [];
      }
      const list: string[] = JSON.parse(text) as string[];
      return Array.isArray(list) ? list : [];
    } catch (error) {
      return [];
    }
  }

  private rememberRoot(uri: string): void {
    const list: string[] = this.loadRoots();
    if (list.includes(uri)) {
      return;
    }
    list.push(uri);
    this.saveRoots(list);
  }

  private saveRoots(roots: string[]): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    try {
      const file = fs.openSync(`${ctx.filesDir}/${ROOTS_FILE}`,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, JSON.stringify(roots));
      fs.closeSync(file);
    } catch (error) {
      // 记不住目录不影响本次扫描
    }
  }

  private loadCache(): void {
    if (this.cacheLoaded) {
      return;
    }
    this.cacheLoaded = true;
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    try {
      const text: string = fs.readTextSync(`${ctx.filesDir}/${CACHE_FILE}`);
      if (text.length === 0) {
        return;
      }
      const parsed = JSON.parse(text) as Record<string, Object>;
      const version: Object | undefined = parsed['v'];
      if (version === undefined || Number(version) !== CACHE_VERSION) {
        // 旧版缓存（曾出现"歌名/封面串台"）连同旧封面一起作废，避免继续发错图
        this.cache = {};
        this.clearCovers();
        return;
      }
      const entries = parsed['e'] as Record<string, CacheEntry>;
      if (entries !== undefined && entries !== null) {
        this.cache = entries;
      }
    } catch (error) {
      this.cache = {};
    }
  }

  /** 清掉旧封面（缓存结构升级时用，封面会按新结果重建） */
  private clearCovers(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    const dir: string = `${ctx.filesDir}/local_covers`;
    try {
      const names: string[] = fs.listFileSync(dir);
      for (const one of names) {
        try {
          fs.unlinkSync(`${dir}/${one}`);
        } catch (error) {
          // 单个删不掉不影响
        }
      }
    } catch (error) {
      // 目录不存在
    }
  }

  private saveCache(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    try {
      const payload: CacheFile = { v: CACHE_VERSION, e: this.cache };
      const file = fs.openSync(`${ctx.filesDir}/${CACHE_FILE}`,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, JSON.stringify(payload));
      fs.closeSync(file);
    } catch (error) {
      this.diag(`save cache failed ${JSON.stringify(error)}`);
    }
  }

  // -------------------------------------------------------------------- 工具

  private isAudioFile(name: string): boolean {
    const ext: string = this.extOf(name);
    return AUDIO_EXT.includes(ext);
  }

  private extOf(name: string): string {
    const dot: number = name.lastIndexOf('.');
    if (dot < 0 || dot === name.length - 1) {
      return '';
    }
    return name.substring(dot + 1).toLowerCase();
  }

  private stripExt(name: string): string {
    const dot: number = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  private baseName(path: string): string {
    const idx: number = path.lastIndexOf('/');
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  private dirOf(path: string): string {
    const idx: number = path.lastIndexOf('/');
    return idx > 0 ? path.substring(0, idx) : path;
  }

  private labelOf(uri: string): string {
    let decoded: string = uri;
    try {
      decoded = decodeURIComponent(uri);
    } catch (error) {
      decoded = uri;
    }
    const trimmed: string = decoded.endsWith('/') ? decoded.substring(0, decoded.length - 1) : decoded;
    const idx: number = trimmed.lastIndexOf('/');
    const label: string = idx >= 0 ? trimmed.substring(idx + 1) : trimmed;
    return label.length > 0 ? label : '本地';
  }

  private hash(text: string): string {
    let h: number = 5381;
    for (let i: number = 0; i < text.length; i++) {
      h = ((h * 33) ^ text.charCodeAt(i)) >>> 0;
    }
    return h.toString(16);
  }
}

interface Cursor {
  value: number;
}


