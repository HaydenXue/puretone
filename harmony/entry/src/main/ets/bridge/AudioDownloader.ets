import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, fileShare, picker } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { BridgeEmitter } from './BridgeTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'EchoDownload';

/** 下载落盘根目录（应用沙箱内，播放与插件读取都不需要额外权限） */
const MUSIC_DIR: string = 'Music';

/** Web 侧能直接 <audio> 播、原生也能还原成本地文件的虚拟源 */
const MEDIA_ORIGIN: string = 'https://melune.local/__melune/media?p=';

/**
 * 歌曲下载的鸿蒙实现。
 *
 * r118 之前 EchoSystemHandler 里 downloadAudioFile / cancelAudioDownload 是统一的空壳，
 * 直接返回 {started:false, cancelled:false, downloading:false}。
 * 插件（以及任何走 host.downloadAudioFile 的页面）拿到这个结果后依然把任务记成"已完成"，
 * 于是列表里出现 "FLAC 0 B" —— 界面上是"已下载"，磁盘上没有数据。
 *
 * 这里补上真正的能力：
 *   1. http 拉流 → 写 filesDir/Music/<subfolder>/<歌名>.<ext>，边下边推 audioDownloadProgress；
 *   2. 落盘后**校验字节数**：0 字节一律判失败、删掉空文件、把错误回给调用方（不再伪装成功）；
 *   3. 顺手清理历史遗留的 0 字节文件（之前空壳实现留下的"已下载"条目）；
 *   4. skipExisting 命中且文件确实非空才跳过，空文件不算"已存在"；
 *   5. 可选写同名 .lrc。
 */
export class AudioDownloader {
  private context: common.UIAbilityContext | null = null;
  private emitter: BridgeEmitter | null = null;
  private active: Map<string, http.HttpRequest> = new Map<string, http.HttpRequest>();
  private purged: boolean = false;
  /** 用户挑过的"系统可见"目录（持久授权），下载完镜像一份过去 */
  private savedTreeUri: string = '';
  private treeLoaded: boolean = false;
  private pickerBusy: boolean = false;
  private pickerDeclines: number = 0;
  private pickerAsks: number = 0;
  /** 这一轮已经给哪个目录补存过老文件，避免反复整库复制 */
  private migratedTree: string = '';

  attach(context: common.UIAbilityContext): void {
    this.context = context;
    // 冷启动后补存一次：以前镜像静默失败留下的老歌，进「文件」里才找得到
    setTimeout(() => {
      const known: string = this.loadSavedTree();
      if (known.length > 0) {
        void this.migrateExisting(known);
      }
    }, 4000);
  }

  /** EchoSystem.syncDownloadedToFolder：把沙箱里下好的歌补进系统可见目录 */
  async syncToFolder(): Promise<string> {
    let tree: string = this.loadSavedTree();
    if (tree.length === 0) {
      tree = await this.pickTree();
    }
    if (tree.length === 0) {
      return JSON.stringify({ ok: false, count: 0, folder: '', error: '还没有授权下载目录' });
    }
    const count: number = await this.migrateExisting(tree);
    return JSON.stringify({ ok: true, count: count, folder: this.treePath(tree) });
  }

  setEmitter(emitter: BridgeEmitter): void {
    this.emitter = emitter;
  }

  /**
   * EchoSystem.saveImageToGallery：把 base64 图片落到沙箱 Pictures，
   * 并尽量镜像一份到用户已授权的系统可见目录（「文件」里能直接看到）。
   */
  async saveBase64Image(base64Image: string, fileName: string): Promise<string> {
    const ctx: common.UIAbilityContext | null = this.context;
    if (ctx === null) {
      return JSON.stringify({ saved: false, ok: false, error: 'not attached' });
    }
    let raw: string = base64Image === undefined || base64Image === null ? '' : String(base64Image);
    const comma: number = raw.indexOf('base64,');
    if (comma >= 0) {
      raw = raw.substring(comma + 7);
    }
    if (raw.length === 0) {
      return JSON.stringify({ saved: false, ok: false, error: 'empty image' });
    }
    let bytes: Uint8Array;
    try {
      const helper: util.Base64Helper = new util.Base64Helper();
      bytes = helper.decodeSync(raw);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'decode image failed: %{public}s', err.message);
      return JSON.stringify({ saved: false, ok: false, error: 'decode failed' });
    }
    const dir: string = `${ctx.filesDir}/Pictures`;
    this.ensureDir(dir);
    let name: string = this.sanitize(fileName === undefined || fileName === null ? '' : fileName);
    if (name.length === 0) {
      name = `MELUNE_Cover_${Date.now()}.jpg`;
    }
    const path: string = `${dir}/${name}`;
    let size: number = 0;
    try {
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, bytes.buffer as ArrayBuffer);
      fs.closeSync(file);
      size = this.fileSize(path);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'write image failed: %{public}s', err.message);
      return JSON.stringify({ saved: false, ok: false, error: 'write failed' });
    }
    if (size <= 0) {
      return JSON.stringify({ saved: false, ok: false, error: 'empty file' });
    }
    // 镜像到系统可见目录（用户已授权过下载目录时才会成功）
    let folder: string = '';
    const tree: string = this.loadSavedTree();
    if (tree.length > 0) {
      const treeDir: string = this.treePath(tree);
      if (treeDir.length > 0) {
        const copied: string = this.copyIntoDir(treeDir, tree, name, path, []);
        if (copied.length > 0) {
          folder = treeDir;
        }
      }
    }
    hilog.info(DOMAIN, TAG, 'image saved size=%{public}d folder=%{public}s', size, folder);
    return JSON.stringify({ saved: true, ok: true, path: path, folder: folder });
  }

  private rootDir(): string {
    const ctx = this.context;
    if (ctx === null) {
      throw new Error('AudioDownloader not attached');
    }
    return `${ctx.filesDir}/${MUSIC_DIR}`;
  }

  private sanitize(raw: string): string {
    // 文件名/目录名清洗：路径分隔符与 Windows/鸿蒙都不接受的字符统一换成下划线
    let out: string = raw;
    const banned: string[] = ['/', '\\', ':', '*', '?', '"', '<', '>', '|', '\n', '\r', '\t'];
    for (const ch of banned) {
      out = out.split(ch).join('_');
    }
    out = out.trim();
    // 目录穿越防护
    while (out.startsWith('.')) {
      out = out.substring(1);
    }
    if (out.length > 96) {
      out = out.substring(0, 96);
    }
    return out;
  }

  private optStr(options: Record<string, Object>, key: string): string {
    const value = options[key];
    if (value === undefined || value === null) {
      return '';
    }
    return String(value);
  }

  private optBool(options: Record<string, Object>, key: string): boolean {
    const value = options[key];
    if (value === undefined || value === null) {
      return false;
    }
    return value === true || String(value) === 'true';
  }

  private headersOf(options: Record<string, Object>): Record<string, string> {
    const out: Record<string, string> = {
      'User-Agent': 'Mozilla/5.0 (HarmonyOS; Melune) AppleWebKit/537.36 (KHTML, like Gecko) Safari/537.36'
    };
    const raw = options['headers'];
    if (raw !== undefined && raw !== null) {
      try {
        const parsed = JSON.parse(JSON.stringify(raw)) as Record<string, Object>;
        for (const key of Object.keys(parsed)) {
          const v = parsed[key];
          if (v !== undefined && v !== null) {
            out[key] = String(v);
          }
        }
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'headers parse failed');
      }
    }
    return out;
  }

  private fileSize(path: string): number {
    try {
      if (!fs.accessSync(path)) {
        return -1;
      }
      return fs.statSync(path).size;
    } catch (error) {
      return -1;
    }
  }

  private ensureDir(dir: string): void {
    if (fs.accessSync(dir)) {
      return;
    }
    fs.mkdirSync(dir, true);
  }

  /**
   * 清掉历史留下的 0 字节音频：旧空壳实现只写了记录没写数据，
   * 这些文件在列表里显示"已下载"却播不了，留着只会继续误导。
   */
  private purgeEmptyFiles(dir: string): void {
    if (this.purged) {
      return;
    }
    this.purged = true;
    try {
      if (!fs.accessSync(dir)) {
        return;
      }
      const names: string[] = fs.listFileSync(dir);
      for (const name of names) {
        const full = `${dir}/${name}`;
        try {
          const st = fs.statSync(full);
          if (st.isDirectory()) {
            this.purgeEmptyFilesInner(full);
            continue;
          }
          const ok: boolean = /\.(flac|mp3|m4a|aac|ogg|wav|ape|wma)$/i.test(name);
          if (ok && st.size <= 0) {
            fs.unlinkSync(full);
            hilog.info(DOMAIN, TAG, 'purged empty file %{public}s', name);
          }
        } catch (error) {
          // 单个文件失败不影响整体
        }
      }
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'purgeEmptyFiles failed: %{public}s', err.message);
    }
  }

  private purgeEmptyFilesInner(dir: string): void {
    try {
      const names: string[] = fs.listFileSync(dir);
      for (const name of names) {
        const full = `${dir}/${name}`;
        try {
          const st = fs.statSync(full);
          if (st.isDirectory()) {
            this.purgeEmptyFilesInner(full);
            continue;
          }
          if (/\.(flac|mp3|m4a|aac|ogg|wav|ape|wma)$/i.test(name) && st.size <= 0) {
            fs.unlinkSync(full);
          }
        } catch (error) {
          // ignore
        }
      }
    } catch (error) {
      // ignore
    }
  }

  private emitProgress(taskId: string, received: number, total: number, stage: string): void {
    const emitter = this.emitter;
    if (emitter === null) {
      return;
    }
    const payload: string = JSON.stringify({
      taskId: taskId,
      receivedBytes: received,
      totalBytes: total,
      speedBytesPerSec: 0,
      stage: stage
    });
    try {
      emitter.emit('EchoSystem', 'audioDownloadProgress', payload);
    } catch (error) {
      // 推送失败不影响下载
    }
  }

  /** 成功结果：file:// 路径给原生播放/显示，playUrl 给 Web <audio>，externalPath 是系统「文件」里那份 */
  private ok(savedPath: string, bytes: number, lrcWritten: boolean, skipped: boolean,
    externalPath: string = ''): string {
    const localPath: string = savedPath.startsWith('file://') ? savedPath.substring(7) : savedPath;
    return JSON.stringify({
      skipped: skipped,
      savedPath: savedPath,
      contentUri: savedPath,
      playUrl: `${MEDIA_ORIGIN}${encodeURIComponent(localPath)}`,
      externalPath: externalPath,
      systemPath: externalPath,
      bytesWritten: bytes,
      tagged: false,
      lrcWritten: lrcWritten,
      ok: true
    });
  }

  private treeFile(): string {
    const ctx = this.context;
    if (ctx === null) {
      return '';
    }
    return `${ctx.filesDir}/download_tree_uri.txt`;
  }

  /** 读上次用户选定的可见目录（冷启动后仍生效） */
  private loadSavedTree(): string {
    if (this.treeLoaded) {
      return this.savedTreeUri;
    }
    this.treeLoaded = true;
    const path: string = this.treeFile();
    if (path.length === 0) {
      return '';
    }
    try {
      const text: string = fs.readTextSync(path);
      this.savedTreeUri = text.trim();
    } catch (error) {
      this.savedTreeUri = '';
    }
    return this.savedTreeUri;
  }

  private saveSavedTree(uri: string): void {
    this.savedTreeUri = uri;
    this.treeLoaded = true;
    const path: string = this.treeFile();
    if (path.length === 0) {
      return;
    }
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, uri);
      } finally {
        fs.closeSync(file);
      }
    } catch (error) {
      // 记不住目录不影响本次镜像
    }
  }

  /** 本地音乐已经授权过的目录（用户此前扫歌时授权过，可直接写） */
  private localMusicRoots(): string[] {
    const ctx = this.context;
    if (ctx === null) {
      return [];
    }
    try {
      const text: string = fs.readTextSync(`${ctx.filesDir}/local_audio_roots.json`);
      if (text.trim().length === 0) {
        return [];
      }
      const list: string[] = JSON.parse(text) as string[];
      if (!Array.isArray(list)) {
        return [];
      }
      return list.filter((one: string) => one !== undefined && one !== null && String(one).startsWith('file://'));
    } catch (error) {
      return [];
    }
  }

  /** 兜底：弹一次目录选择器，让用户选一个系统里看得见的位置 */
  private async pickTree(): Promise<string> {
    if (this.pickerBusy) {
      return '';
    }
    // 用户明确取消过两次就不再打扰
    if (this.pickerDeclines >= 2) {
      return '';
    }
    this.pickerAsks += 1;
    this.pickerBusy = true;
    try {
      const ctx = this.context;
      if (ctx === null) {
        return '';
      }
      const viewPicker = new picker.DocumentViewPicker(ctx);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      const uris: string[] = await viewPicker.select(options);
      if (uris === undefined || uris === null || uris.length === 0) {
        this.pickerDeclines += 1;
        return '';
      }
      const uri: string = uris[0];
      if (uri === undefined || uri === null || uri.length === 0) {
        this.pickerDeclines += 1;
        return '';
      }
      this.saveSavedTree(uri);
      this.persistTree(uri);
      hilog.info(DOMAIN, TAG, 'picked download dir %{public}s', uri);
      return uri;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'pick tree failed: %{public}s', err.message);
      this.pickerDeclines += 1;
      return '';
    } finally {
      this.pickerBusy = false;
    }
  }

  private knownRootsOne(): string {
    const roots: string[] = this.localMusicRoots();
    return roots.length > 0 ? roots[roots.length - 1] : '';
  }

  /**
   * 决定"系统可见"的落点，优先级：
   *   1. 页面直接给的目录（safTreeUri / treeUri / targetDir / folderUri / safTreeUris[0]）
   *   2. 上次为下载挑过的目录（持久授权）
   *   3. 本地音乐已授权过的目录（用户不用再操作一次）
   *   4. 弹一次选择器让用户挑（沙箱对系统「文件」不可见，这是唯一合规出口）
   */
  private async resolveTree(options: Record<string, Object>): Promise<string> {
    const keys: string[] = ['safTreeUri', 'treeUri', 'targetDir', 'folderUri', 'directoryUri', 'dirUri'];
    for (const key of keys) {
      const value: string = this.optStr(options, key).trim();
      if (value.length > 0) {
        this.saveSavedTree(value);
        return value;
      }
    }
    const rawList = options['safTreeUris'];
    if (rawList !== undefined && rawList !== null) {
      try {
        const list = JSON.parse(JSON.stringify(rawList)) as string[];
        if (Array.isArray(list) && list.length > 0) {
          const first = list[0];
          if (first !== undefined && first !== null && String(first).length > 0) {
            this.saveSavedTree(String(first));
            return String(first);
          }
        }
      } catch (error) {
        // ignore
      }
    }
    const saved: string = this.loadSavedTree();
    if (saved.length > 0) {
      return saved;
    }
    const roots: string[] = this.localMusicRoots();
    if (roots.length > 0) {
      const pick: string = roots[roots.length - 1];
      this.saveSavedTree(pick);
      return pick;
    }
    return await this.pickTree();
  }

  /** safTreeUri（用户在「下载设置」里选的目录）→ 真实路径，拿不到就返回空串 */
  private treePath(treeUri: string): string {
    const uri: string = treeUri.trim();
    if (uri.length === 0) {
      return '';
    }
    if (!uri.startsWith('file://')) {
      return uri;
    }
    try {
      const mapped: string = new fileUri.FileUri(uri).path;
      if (mapped !== undefined && mapped.length > 0) {
        return mapped;
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'treePath FileUri failed');
    }
    return uri.replace(/^file:\/\//, '');
  }

  /**
   * 拿目录的写权限：持久授权只保证「下次还记得这个目录」，
   * 本次进程还得 activate 一次才写得到系统可见的位置里去。
   * 不 activate 直接 copy，会以 13900001/13900012 静默失败——
   * 表现就是「下载完成了，但手机文件夹里找不到」。
   */
  private async ensureTreeWrite(treeUri: string): Promise<boolean> {
    const uri: string = treeUri.trim();
    if (uri.length === 0) {
      return false;
    }
    const policy: fileShare.PolicyInfo = {
      uri: uri,
      operationMode: fileShare.OperationMode.WRITE_MODE
    };
    const policies: fileShare.PolicyInfo[] = [policy];
    try {
      await fileShare.persistPermission(policies);
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'persist tree perm failed: %{public}s', err.message);
    }
    try {
      await fileShare.activatePermission(policies);
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'activate tree perm failed code=%{public}d msg=%{public}s', err.code, err.message);
      return false;
    }
  }

  /**
   * 按用户选的下载目录再落一份：沙箱对系统「文件」不可见，
   * 只有用户用选择器授权过的目录才是真·系统可见的。
   */
  private async mirrorToTree(treeUri: string, fileName: string, sourcePath: string,
    extras: string[] = []): Promise<string> {
    const dir: string = this.treePath(treeUri);
    if (dir.length === 0) {
      return '';
    }
    const granted: boolean = await this.ensureTreeWrite(treeUri);
    let copied: string = this.copyIntoDir(dir, treeUri, fileName, sourcePath, extras);
    if (copied.length === 0 && granted) {
      // 授权刚激活时文件系统可能还没同步，隔一小会儿再试一次
      await new Promise<void>((resolve: () => void) => {
        setTimeout(() => {
          resolve();
        }, 120);
      });
      copied = this.copyIntoDir(dir, treeUri, fileName, sourcePath, extras);
    }
    return copied;
  }

  private copyIntoDir(dir: string, treeUri: string, fileName: string, sourcePath: string,
    extras: string[]): string {
    try {
      if (fs.accessSync(dir)) {
        const st = fs.statSync(dir);
        if (!st.isDirectory()) {
          return '';
        }
      } else {
        fs.mkdirSync(dir, true);
      }
      const dest: string = `${dir}/${fileName}`;
      fs.copyFileSync(sourcePath, dest);
      const size: number = this.fileSize(dest);
      if (size <= 0) {
        return '';
      }
      for (const extra of extras) {
        if (extra === undefined || extra === null || extra.length === 0) {
          continue;
        }
        try {
          fs.copyFileSync(extra, `${dir}/${this.baseNameOf(extra)}`);
        } catch (error) {
          // 附件（封面/歌词）没镜像成功不影响音频
        }
      }
      this.persistTree(treeUri);
      hilog.info(DOMAIN, TAG, 'mirrored to tree dir size=%{public}d', size);
      return `file://${dest}`;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'mirror to tree failed: %{public}s code=%{public}d', err.message, err.code);
      // 目录授权可能已失效：清掉缓存，下次重新让用户挑
      if (err.code === 13900012 || err.code === 13900001 || err.code === 201) {
        this.saveSavedTree('');
      }
      return '';
    }
  }

  /**
   * 把沙箱里已经下好的东西一次性补存到系统可见目录：
   * 之前授权没激活导致镜像失败的老文件，「找不到」就是它们。
   */
  private async migrateExisting(treeUri: string): Promise<number> {
    const uri: string = treeUri.trim();
    if (uri.length === 0) {
      return 0;
    }
    const dir: string = this.treePath(uri);
    if (dir.length === 0) {
      return 0;
    }
    const granted: boolean = await this.ensureTreeWrite(uri);
    if (!granted) {
      hilog.warn(DOMAIN, TAG, 'migrate skipped: no write permission');
      return 0;
    }
    let root: string = '';
    try {
      root = this.rootDir();
    } catch (error) {
      return 0;
    }
    if (!fs.accessSync(root)) {
      return 0;
    }
    let count: number = 0;
    const files: string[] = this.walkFiles(root);
    for (const file of files) {
      const name: string = this.baseNameOf(file);
      if (!/\.(flac|mp3|m4a|aac|ogg|wav|ape|wma|lrc|jpg|jpeg|png)$/i.test(name)) {
        continue;
      }
      const rel: string = file.substring(root.length + 1);
      const slash: number = rel.lastIndexOf('/');
      const targetDir: string = slash > 0 ? `${dir}/${rel.substring(0, slash)}` : dir;
      try {
        if (!fs.accessSync(targetDir)) {
          fs.mkdirSync(targetDir, true);
        }
        const dest: string = `${targetDir}/${name}`;
        const srcSize: number = this.fileSize(file);
        const dstSize: number = this.fileSize(dest);
        if (srcSize > 0 && dstSize !== srcSize) {
          fs.copyFileSync(file, dest);
          count++;
        }
      } catch (error) {
        const err = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'migrate one failed code=%{public}d', err.code);
      }
    }
    hilog.info(DOMAIN, TAG, 'migrated %{public}d files to tree dir', count);
    return count;
  }

  private walkFiles(dir: string): string[] {
    const out: string[] = [];
    try {
      const names: string[] = fs.listFileSync(dir);
      for (const name of names) {
        const full = `${dir}/${name}`;
        try {
          const st = fs.statSync(full);
          if (st.isDirectory()) {
            const inner: string[] = this.walkFiles(full);
            for (const one of inner) {
              out.push(one);
            }
          } else {
            out.push(full);
          }
        } catch (error) {
          // 单个失败不影响整体
        }
      }
    } catch (error) {
      // ignore
    }
    return out;
  }

  /** 把目录授权持久化，下次冷启动还能写 */
  private persistTree(treeUri: string): void {
    if (!treeUri.startsWith('file://')) {
      return;
    }
    try {
      const policy: fileShare.PolicyInfo = {
        uri: treeUri,
        operationMode: fileShare.OperationMode.WRITE_MODE
      };
      fileShare.persistPermission([policy]).then(() => {
        hilog.info(DOMAIN, TAG, 'tree permission persisted');
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'persist tree failed: %{public}s', error.message);
      });
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'persist tree throw: %{public}s', err.message);
    }
  }

  private baseNameOf(path: string): string {
    const at: number = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return at >= 0 ? path.substring(at + 1) : path;
  }

  private coverUrlOf(options: Record<string, Object>): string {
    const keys: string[] = ['coverUrl', 'cover', 'picUrl', 'albumCover', 'artworkUrl', 'imageUrl'];
    for (const key of keys) {
      const value: string = this.optStr(options, key).trim();
      if (value.length > 0) {
        return value;
      }
    }
    return '';
  }

  /**
   * 拉封面图存成 <歌名>.jpg。
   * 音源给的 FLAC 往往不带内嵌封面，扫描时就"有歌没图"；
   * 这里把页面已有的封面地址落地成外挂封面，扫描器认它。
   */
  private async downloadCover(url: string, options: Record<string, Object>, dir: string,
    baseName: string): Promise<string> {
    if (url.length === 0) {
      return '';
    }
    const target: string = `${dir}/${baseName}.jpg`;
    if (this.fileSize(target) > 0) {
      return target;
    }
    const headers: Record<string, string> = this.headersOf(options);
    // 音乐 CDN 常见 403：补一个来源站 Referer
    const origin: RegExpMatchArray | null = url.match(/^(https?:\/\/[^\/]+)/);
    if (origin !== null) {
      headers['Referer'] = `${origin[1]}/`;
      headers['Accept'] = 'image/avif,image/webp,image/*,*/*;q=0.8';
    }
    const request = http.createHttp();
    try {
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        usingCache: false,
        connectTimeout: 15000,
        readTimeout: 30000
      });
      if (response.responseCode < 200 || response.responseCode >= 300) {
        hilog.warn(DOMAIN, TAG, 'cover http %{public}d', response.responseCode);
        return '';
      }
      const result = response.result;
      if (!(result instanceof ArrayBuffer)) {
        return '';
      }
      const buffer = result as ArrayBuffer;
      if (buffer.byteLength < 256) {
        return '';
      }
      const file = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, buffer);
      } finally {
        fs.closeSync(file);
      }
      if (this.fileSize(target) <= 0) {
        try {
          fs.unlinkSync(target);
        } catch (error) {
          // ignore
        }
        return '';
      }
      hilog.info(DOMAIN, TAG, 'cover saved bytes=%{public}d', buffer.byteLength);
      return target;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cover download failed: %{public}s', err.message);
      return '';
    } finally {
      try {
        request.destroy();
      } catch (error) {
        // ignore
      }
    }
  }

  private fail(reason: string): string {
    hilog.warn(DOMAIN, TAG, 'download failed: %{public}s', reason);
    return JSON.stringify({
      skipped: false,
      savedPath: '',
      contentUri: '',
      bytesWritten: 0,
      tagged: false,
      lrcWritten: false,
      ok: false,
      error: reason
    });
  }

  /** EchoSystem.downloadAudioFile */
  async start(options: Record<string, Object>): Promise<string> {
    const url: string = this.optStr(options, 'url').trim();
    const taskId: string = this.optStr(options, 'taskId').length > 0
      ? this.optStr(options, 'taskId')
      : `dl_${Date.now()}`;
    if (url.length === 0) {
      return this.fail('下载地址为空');
    }

    let ext: string = this.sanitize(this.optStr(options, 'ext')).toLowerCase();
    if (ext.startsWith('.')) {
      ext = ext.substring(1);
    }
    if (ext.length === 0) {
      ext = 'flac';
    }
    let baseName: string = this.sanitize(this.optStr(options, 'baseFileName'));
    if (baseName.length === 0) {
      baseName = `track_${Date.now()}`;
    }
    const subRaw: string = this.optStr(options, 'subfolder');
    const root: string = this.rootDir();
    let dir: string = root;
    if (subRaw.length > 0) {
      const parts: string[] = subRaw.split('/');
      for (const part of parts) {
        const safe = this.sanitize(part);
        if (safe.length > 0) {
          dir = `${dir}/${safe}`;
        }
      }
    }
    const targetPath: string = `${dir}/${baseName}.${ext}`;

    try {
      this.ensureDir(dir);
    } catch (error) {
      const err = error as BusinessError;
      return this.fail(`创建下载目录失败：${err.message}`);
    }
    this.purgeEmptyFiles(root);

    // 已存在且确实有数据才跳过；0 字节的在上面已经被清掉了
    if (this.optBool(options, 'skipExisting')) {
      const size: number = this.fileSize(targetPath);
      if (size > 0) {
        // 文件已存在，但封面可能还没落地（老版本下载的），这里补一次
        const coverUrlSkip: string = this.coverUrlOf(options);
        let coverSkip: string = '';
        if (coverUrlSkip.length > 0) {
          coverSkip = await this.downloadCover(coverUrlSkip, options, dir, baseName);
        }
        const known: string = this.loadSavedTree().length > 0 ? this.loadSavedTree() : this.knownRootsOne();
        const mirroredSkip: string = known.length > 0
          ? await this.mirrorToTree(known, `${baseName}.${ext}`, targetPath, coverSkip.length > 0 ? [coverSkip] : [])
          : '';
        return this.ok(`file://${targetPath}`, size, false, true, mirroredSkip);
      }
    }

    // 同 taskId 重复下发，先把旧的掐掉
    const prev = this.active.get(taskId);
    if (prev !== undefined) {
      try {
        prev.destroy();
      } catch (error) {
        // ignore
      }
      this.active.delete(taskId);
    }

    const request = http.createHttp();
    this.active.set(taskId, request);
    let totalBytes: number = 0;
    let lastEmit: number = 0;
    request.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
      totalBytes = info.totalSize;
      const now: number = Date.now();
      // 100ms 节流，别把桥淹了
      if (now - lastEmit >= 100 || info.receiveSize >= info.totalSize) {
        lastEmit = now;
        this.emitProgress(taskId, info.receiveSize, info.totalSize, 'downloading');
      }
    });

    try {
      this.emitProgress(taskId, 0, 0, 'downloading');

      // 边收边写：鸿蒙 http 在订阅 dataReceive 后会把响应体按块推进来，
      // 既省内存，也保证 FLAC/大文件不会因为一次性缓冲被系统掐掉。
      const file = fs.openSync(targetPath,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      let streamed: number = 0;
      let writeError: string = '';
      request.on('dataReceive', (chunk: ArrayBuffer) => {
        if (writeError.length > 0 || chunk === undefined || chunk === null) {
          return;
        }
        try {
          fs.writeSync(file.fd, chunk);
          streamed += chunk.byteLength;
        } catch (error) {
          const err = error as BusinessError;
          writeError = err.message;
        }
      });

      let responseCode: number = 0;
      let bufferResult: ArrayBuffer | null = null;
      try {
        const response = await request.request(url, {
          method: http.RequestMethod.GET,
          header: this.headersOf(options),
          expectDataType: http.HttpDataType.ARRAY_BUFFER,
          usingCache: false,
          connectTimeout: 20000,
          readTimeout: 120000
        });
        responseCode = response.responseCode;
        const result = response.result;
        if (result instanceof ArrayBuffer && (result as ArrayBuffer).byteLength > 0) {
          bufferResult = result as ArrayBuffer;
        }
      } finally {
        try {
          request.off('dataReceive');
        } catch (error) {
          // ignore
        }
        fs.closeSync(file);
      }
      this.active.delete(taskId);

      if (writeError.length > 0) {
        return this.fail(`写入文件失败：${writeError}`);
      }
      if (responseCode < 200 || responseCode >= 300) {
        return this.fail(`服务器返回 HTTP ${responseCode}`);
      }

      // 两种取数形态兜底：流式回调没触发时，用 request() 的缓冲结果补写
      if (this.fileSize(targetPath) <= 0 && bufferResult !== null) {
        const buffer: ArrayBuffer = bufferResult;
        if (buffer.byteLength > 0) {
          const f2 = fs.openSync(targetPath,
            fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          try {
            fs.writeSync(f2.fd, buffer);
          } finally {
            fs.closeSync(f2);
          }
        }
      }

      // 落盘后再核一次实际大小：0 字节一律判失败并删空文件，绝不留"已下载"假记录
      const written: number = this.fileSize(targetPath);
      if (written <= 0) {
        try {
          fs.unlinkSync(targetPath);
        } catch (error) {
          // ignore
        }
        return this.fail('下载失败：收到的音频为 0 字节，已删除空文件（请检查音源链接是否失效）');
      }
      if (totalBytes > 0 && written < totalBytes) {
        hilog.warn(DOMAIN, TAG, 'size mismatch written=%{public}d total=%{public}d', written, totalBytes);
      }

      let lrcWritten: boolean = false;
      const lrc: string = this.optStr(options, 'lrcContent');
      if (this.optBool(options, 'writeLrc') && lrc.length > 0) {
        const lrcPath: string = `${dir}/${baseName}.lrc`;
        try {
          const lrcFile = fs.openSync(lrcPath,
            fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
          try {
            fs.writeSync(lrcFile.fd, lrc);
          } finally {
            fs.closeSync(lrcFile);
          }
          lrcWritten = this.fileSize(lrcPath) > 0;
        } catch (error) {
          const err = error as BusinessError;
          hilog.warn(DOMAIN, TAG, 'write lrc failed: %{public}s', err.message);
        }
      }

      this.emitProgress(taskId, written, Math.max(totalBytes, written), 'downloading');
      hilog.info(DOMAIN, TAG, 'downloaded %{public}s bytes=%{public}d', baseName, written);

      // 外挂封面：音源文件常常没有内嵌图，落地一份 <歌名>.jpg 给本地音乐扫描用
      const coverUrl: string = this.coverUrlOf(options);
      const coverPath: string = coverUrl.length > 0
        ? await this.downloadCover(coverUrl, options, dir, baseName)
        : '';

      // 再镜像一份到用户授权过的目录，系统「文件」里才看得到（沙箱本身对系统不可见）
      let tree: string = await this.resolveTree(options);
      const fileName: string = `${baseName}.${ext}`;
      const extras: string[] = [];
      if (lrcWritten) {
        extras.push(`${dir}/${baseName}.lrc`);
      }
      if (coverPath.length > 0) {
        extras.push(coverPath);
      }
      let mirrored: string = tree.length > 0
        ? await this.mirrorToTree(tree, fileName, targetPath, extras)
        : '';
      if (mirrored.length === 0) {
        // 目录写不进去（授权失效 / 选到了只读位置）：让用户当场重挑一个，
        // 挑完立刻把这首写进去，别让他回头再找
        const picked: string = await this.pickTree();
        if (picked.length > 0) {
          tree = picked;
          mirrored = await this.mirrorToTree(tree, fileName, targetPath, extras);
        }
      }
      if (mirrored.length > 0) {
        // 之前因为授权没激活而没镜像成功的老歌，顺手补齐（同一次只跑一遍）
        if (this.migratedTree !== tree) {
          this.migratedTree = tree;
          void this.migrateExisting(tree);
        }
      } else {
        hilog.warn(DOMAIN, TAG, 'mirror failed: downloaded file stays in sandbox only');
      }
      // savedPath 仍指向沙箱文件：播放永远有权限，镜像位置单独用 externalPath 交代
      return this.ok(`file://${targetPath}`, written, lrcWritten, false, mirrored);
    } catch (error) {
      this.active.delete(taskId);
      const err = error as BusinessError;
      // 中断/失败也把可能写了一半的空文件收掉
      const size: number = this.fileSize(targetPath);
      if (size <= 0 && fs.accessSync(targetPath)) {
        try {
          fs.unlinkSync(targetPath);
        } catch (error2) {
          // ignore
        }
      }
      return this.fail(`下载中断：${err.message}`);
    }
  }

  /** EchoSystem.cancelAudioDownload */
  cancel(options: Record<string, Object>): string {
    const taskId: string = this.optStr(options, 'taskId');
    const request = this.active.get(taskId);
    if (request === undefined) {
      return JSON.stringify({ cancelled: false });
    }
    try {
      request.destroy();
    } catch (error) {
      // ignore
    }
    this.active.delete(taskId);
    return JSON.stringify({ cancelled: true });
  }
}
