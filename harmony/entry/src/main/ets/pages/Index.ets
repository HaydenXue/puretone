import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MeluneBridge } from '../bridge/MeluneBridge';
import { LaunchIntent } from '../bridge/LaunchIntent';

const DOMAIN: number = 0x0000;
const TAG: string = 'MelunePage';

/** 本地虚拟源：所有 web 资源都从这个 https 源供给，避免 resource:// 的 origin=null 被 CORS 拦截 */
const LOCAL_ORIGIN: string = 'https://melune.local/';
const RAWFILE_ROOT: string = 'web/';
/** Web → 原生 的桥接入口，走同源 fetch，绕开 javaScriptProxy 的注册竞态 */
const BRIDGE_PATH: string = '__melune/bridge';
const BRIDGE_QUERY: string = '?p=';
/** 超大 payload 的分片入口，按 id#序号 暂存，齐了再拼回去 */
const CHUNK_PATH: string = '__melune/chunk';
/**
 * 本地媒体（目前是本地音乐的封面图）出口。
 * Web 侧拿到的是 https://melune.local/__melune/media?p=<文件路径>，
 * 同源、可缓存，避开 file:// 跨源被 ArkWeb 拦掉的问题。
 */
const MEDIA_PATH: string = '__melune/media';
const chunkStore: Map<string, string> = new Map<string, string>();

function mimeOf(path: string): string {
  const lower: string = path.toLowerCase();
  if (lower.endsWith('.html') || lower.endsWith('.htm')) {
    return 'text/html';
  }
  if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
    return 'text/javascript';
  }
  if (lower.endsWith('.css')) {
    return 'text/css';
  }
  if (lower.endsWith('.json') || lower.endsWith('.map')) {
    return 'application/json';
  }
  if (lower.endsWith('.svg')) {
    return 'image/svg+xml';
  }
  if (lower.endsWith('.png')) {
    return 'image/png';
  }
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return 'image/jpeg';
  }
  if (lower.endsWith('.webp')) {
    return 'image/webp';
  }
  if (lower.endsWith('.gif')) {
    return 'image/gif';
  }
  if (lower.endsWith('.ico')) {
    return 'image/x-icon';
  }
  if (lower.endsWith('.woff2')) {
    return 'font/woff2';
  }
  if (lower.endsWith('.woff')) {
    return 'font/woff';
  }
  if (lower.endsWith('.ttf')) {
    return 'font/ttf';
  }
  if (lower.endsWith('.mp3')) {
    return 'audio/mpeg';
  }
  if (lower.endsWith('.wav')) {
    return 'audio/wav';
  }
  if (lower.endsWith('.wasm')) {
    return 'application/wasm';
  }
  return 'application/octet-stream';
}

/**
 * 应用唯一页面：一个铺满屏幕的 ArkWeb，加载 rawfile 里的 Web 产物。
 *
 * 为什么不用 Web({ src: $rawfile('web/index.html') })：
 * rawfile 页面跑在 resource:// 源下，origin 为 null，ArkWeb 会把
 * <script type="module"> 和 <link rel=stylesheet> 这类子资源当成跨域请求拦掉
 * （Access ... blocked by CORS policy），结果就是白屏。
 *
 * 所以这里给页面一个虚拟 https 源 https://melune.local/，
 * 用 onInterceptRequest 把该源的请求全部从 rawfile 就地读出来返回，
 * 浏览器侧看到的是同源 https 资源，不存在 CORS 问题。
 */
@Entry
@Component
struct Index {
  private controller: webview.WebviewController = new webview.WebviewController();
  private bridge: MeluneBridge = new MeluneBridge();
  private ctx: common.UIAbilityContext | null = null;
  private mainWin: window.Window | null = null;
  @State firstFrameReady: boolean = false;
  /**
   * 一次性清掉 Web 侧 localStorage 里的「快速队列缓存」。
   * r76/r77 之前的扫描会把上一首的歌名/封面串到下一首，那批脏数据同时被写进了
   * localStorage 的 melune.queue.fast.v1，启动恢复播放时封面和歌名对不上。
   * 这里在文档开始执行前删掉这个键，让队列改从 kv（已被本地清洗过一次）恢复。
   */
  @State queueCachePurgeScript: string = '';

  private prepareQueueCachePurge(ctx: common.UIAbilityContext): void {
    const marker: string = `${ctx.filesDir}/web_queue_purge_v2`;
    try {
      if (fs.accessSync(marker)) {
        return;
      }
    } catch (error) {
      // 文件不存在，继续清理
    }
    this.queueCachePurgeScript = "try{localStorage.removeItem('melune.queue.fast.v1');}catch(e){}";
    try {
      const file = fs.openSync(marker, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, '1');
      fs.closeSync(file);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'write purge marker failed: %{public}s', err.message);
    }
  }

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.ctx = ctx;
    this.prepareQueueCachePurge(ctx);
    this.bridge.attach(this.controller, ctx);
    // 系统深浅色切换 → 推给 Web，让 appearance='system' 实时生效
    ctx.eventHub.on('melune.appearance', (isDark: boolean) => {
      this.bridge.notifyAppearance(isDark);
    });
    // 实况窗 / 锁屏卡片点击 → 进播放页
    ctx.eventHub.on('melune.openNowPlaying', () => {
      this.bridge.notifyOpenNowPlaying();
    });
    // 桌面卡片按钮带参拉起（App 当时没在运行）→ 补执行那一次点击
    ctx.eventHub.on('melune.cardCommand', (command: string) => {
      this.bridge.notifyCardCommand(command);
    });
    this.bindWindowEvents();
  }

  /**
   * 监听窗口尺寸与安全区变化。
   *
   * 播放页横屏舞台要旋转窗口，转过去之后系统栏会换到左右两边，
   * Web 侧的 --safe-* 变量是开机时那一份，不重推就会一直被刘海/手势条压住。
   */
  private async bindWindowEvents(): Promise<void> {
    const ctx = this.ctx;
    if (ctx === null) {
      return;
    }
    try {
      const win: window.Window = await window.getLastWindow(ctx);
      this.mainWin = win;
      win.on('windowSizeChange', (size: window.Size) => {
        hilog.info(DOMAIN, TAG, 'window size %{public}sx%{public}s',
          String(size.width), String(size.height));
        this.bridge.notifyInsetsChange();
      });
      win.on('avoidAreaChange', (options: window.AvoidAreaOptions) => {
        hilog.info(DOMAIN, TAG, 'avoid area changed: %{public}s', String(options.type));
        this.bridge.notifyInsetsChange();
      });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'bindWindowEvents failed: %{public}s', err.message);
    }
  }

  aboutToDisappear(): void {
    this.ctx?.eventHub.off('melune.appearance');
    this.ctx?.eventHub.off('melune.openNowPlaying');
    this.ctx?.eventHub.off('melune.cardCommand');
    const win = this.mainWin;
    if (win !== null) {
      try {
        win.off('windowSizeChange');
        win.off('avoidAreaChange');
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        hilog.warn(DOMAIN, TAG, 'unbind window events failed: %{public}s', err.message);
      }
      this.mainWin = null;
    }
  }

  /**
   * 侧滑返回手势 / 返回键。
   *
   * 返回 false 时系统会直接退出 Ability → 掉回桌面（之前的行为）；
   * 这里统一消费掉，把事件转给 Web，由 App.vue 的分层返回逻辑决定：
   *   关弹层 → 关插件详情 → 退页面路由 → 栈底才移入后台。
   */
  onBackPress(): boolean {
    if (!this.firstFrameReady || this.ctx === null) {
      // 页面还没渲染出来，交给系统默认处理（直接退出，避免黑屏卡住）
      return false;
    }
    this.bridge.notifyHardwareBack();
    return true;
  }

  /** 桥接通道：/__melune/bridge?p=<encodeURIComponent(json)>，同步返回 ack */
  private bridgeResponse(url: string): WebResourceResponse {
    const response: WebResourceResponse = new WebResourceResponse();
    response.setResponseCode(200);
    response.setResponseMimeType('application/json');
    response.setResponseEncoding('utf-8');
    response.setResponseHeader([
      { headerKey: 'Access-Control-Allow-Origin', headerValue: '*' },
      { headerKey: 'Cache-Control', headerValue: 'no-store' }
    ]);

    const at: number = url.indexOf(BRIDGE_QUERY);
    if (at < 0) {
      response.setResponseData('{"ok":false,"error":"missing payload"}');
      return response;
    }
    try {
      const raw: string = decodeURIComponent(url.substring(at + BRIDGE_QUERY.length));
      response.setResponseData(this.bridge.invoke(raw));
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'bridge payload decode failed: %{public}s', err.message);
      response.setResponseData(`{"ok":false,"error":${JSON.stringify(err.message)}}`);
    }
    return response;
  }

  /** 分片通道：等所有分片到齐后拼回原 payload，再走同步受理 */
  private chunkResponse(url: string): WebResourceResponse {
    const response: WebResourceResponse = new WebResourceResponse();
    response.setResponseCode(200);
    response.setResponseMimeType('application/json');
    response.setResponseEncoding('utf-8');
    response.setResponseHeader([
      { headerKey: 'Access-Control-Allow-Origin', headerValue: '*' },
      { headerKey: 'Cache-Control', headerValue: 'no-store' }
    ]);

    const queryAt: number = url.indexOf('?');
    if (queryAt < 0) {
      response.setResponseData('{"ok":false,"error":"missing query"}');
      return response;
    }
    const params: Record<string, string> = {};
    const pairs: string[] = url.substring(queryAt + 1).split('&');
    for (const pair of pairs) {
      const eq: number = pair.indexOf('=');
      if (eq > 0) {
        params[pair.substring(0, eq)] = pair.substring(eq + 1);
      }
    }
    const id: string = params['id'] ?? '';
    const data: string = params['d'] ?? '';
    const index: number = parseInt(params['i'] ?? '-1', 10);
    const total: number = parseInt(params['n'] ?? '0', 10);
    if (id.length === 0 || index < 0 || total <= 0) {
      response.setResponseData('{"ok":false,"error":"bad chunk params"}');
      return response;
    }

    chunkStore.set(`${id}#${index}`, data);

    let joined: string = '';
    let complete: boolean = true;
    for (let cursor: number = 0; cursor < total; cursor++) {
      const piece: string | undefined = chunkStore.get(`${id}#${cursor}`);
      if (piece === undefined) {
        complete = false;
        break;
      }
      joined += piece;
    }
    if (!complete) {
      response.setResponseData('{"ok":true,"pending":true}');
      return response;
    }
    for (let cursor: number = 0; cursor < total; cursor++) {
      chunkStore.delete(`${id}#${cursor}`);
    }
    try {
      response.setResponseData(this.bridge.invoke(decodeURIComponent(joined)));
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'chunk assemble failed: %{public}s', err.message);
      response.setResponseData(`{"ok":false,"error":${JSON.stringify(err.message)}}`);
    }
    return response;
  }

  /**
   * 本地媒体文件（封面图 / 下行音频）：把沙箱里的文件读成响应体。
   * 音频要给 <audio> 用，必须支持 Range（拖动进度、边下边播都靠它）。
   */
  private mediaResponse(url: string, range: string): WebResourceResponse {
    const response: WebResourceResponse = new WebResourceResponse();
    const at: number = url.indexOf('?p=');
    if (at < 0) {
      response.setResponseCode(400);
      response.setResponseMimeType('text/plain');
      response.setResponseData('missing file');
      return response;
    }
    let filePath: string = '';
    try {
      filePath = decodeURIComponent(url.substring(at + 3));
    } catch (error) {
      filePath = '';
    }
    if (filePath.startsWith('file://')) {
      try {
        filePath = new fileUri.FileUri(filePath).path;
      } catch (error) {
        filePath = filePath.substring(7);
      }
    }
    const ctx = this.ctx;
    // 只允许读本应用沙箱内的文件，避免变成任意文件读取通道
    if (ctx === null || filePath.length === 0 || !filePath.startsWith(ctx.filesDir)) {
      response.setResponseCode(403);
      response.setResponseMimeType('text/plain');
      response.setResponseData('forbidden');
      return response;
    }
    let fd: number = -1;
    try {
      const stat = fs.statSync(filePath);
      const total: number = stat.size;
      // 解析 Range: bytes=start-end
      let start: number = 0;
      let end: number = total - 1;
      let partial: boolean = false;
      if (range.length > 0) {
        const eq: number = range.indexOf('=');
        if (eq >= 0) {
          const spec: string = range.substring(eq + 1).trim();
          const dash: number = spec.indexOf('-');
          if (dash >= 0) {
            const head: string = spec.substring(0, dash).trim();
            const tail: string = spec.substring(dash + 1).trim();
            if (head.length > 0) {
              start = parseInt(head, 10);
            }
            if (tail.length > 0) {
              end = parseInt(tail, 10);
            }
            if (isNaN(start) || start < 0) {
              start = 0;
            }
            if (isNaN(end) || end >= total) {
              end = total - 1;
            }
            partial = true;
          }
        }
      }
      if (end < start || start >= total) {
        response.setResponseCode(416);
        response.setResponseMimeType('text/plain');
        response.setResponseHeader([
          { headerKey: 'Content-Range', headerValue: `bytes */${total}` }
        ]);
        response.setResponseData('range not satisfiable');
        return response;
      }
      const length: number = end - start + 1;
      const buffer: ArrayBuffer = new ArrayBuffer(length);
      const file = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
      fd = file.fd;
      if (start > 0 || length < total) {
        fs.readSync(fd, buffer, { offset: start, length: length });
      } else {
        fs.readSync(fd, buffer);
      }
      const headers: Array<webview.WebHeader> = [
        { headerKey: 'Access-Control-Allow-Origin', headerValue: '*' },
        { headerKey: 'Accept-Ranges', headerValue: 'bytes' }
      ];
      if (partial) {
        headers.push({ headerKey: 'Content-Range', headerValue: `bytes ${start}-${end}/${total}` });
        headers.push({ headerKey: 'Content-Length', headerValue: `${length}` });
        response.setResponseCode(206);
      } else {
        // 整段返回时也告诉浏览器支持分段，播放器才会去 seek
        headers.push({ headerKey: 'Content-Length', headerValue: `${total}` });
        headers.push({ headerKey: 'Cache-Control', headerValue: 'public, max-age=604800' });
        response.setResponseCode(200);
      }
      response.setResponseMimeType(mimeOf(filePath));
      response.setResponseHeader(headers);
      response.setResponseData(buffer);
      return response;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'media miss: %{public}s (%{public}s)', filePath, err.message);
      response.setResponseCode(404);
      response.setResponseMimeType('text/plain');
      response.setResponseData('not found');
      return response;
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

  /** 把 https://melune.local/xxx 映射到 rawfile 的 web/xxx */
  private buildResponse(url: string): WebResourceResponse {
    const response: WebResourceResponse = new WebResourceResponse();
    const ctx = this.ctx;
    if (ctx === null) {
      response.setResponseCode(500);
      response.setResponseMimeType('text/plain');
      response.setResponseData('no ability context');
      return response;
    }

    let path: string = url.startsWith(LOCAL_ORIGIN) ? url.substring(LOCAL_ORIGIN.length) : '';
    const queryAt: number = path.indexOf('?');
    if (queryAt >= 0) {
      path = path.substring(0, queryAt);
    }
    const hashAt: number = path.indexOf('#');
    if (hashAt >= 0) {
      path = path.substring(0, hashAt);
    }
    if (path.length === 0 || path.endsWith('/')) {
      path = 'index.html';
    }

    try {
      const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync(RAWFILE_ROOT + path);
      // 用新的 ArrayBuffer 承载，避免 Uint8Array.buffer 的类型转换限制
      const buffer: ArrayBuffer = new ArrayBuffer(bytes.byteLength);
      const view: Uint8Array = new Uint8Array(buffer);
      view.set(bytes);
      const mime: string = mimeOf(path);
      response.setResponseCode(200);
      response.setResponseMimeType(mime);
      if (mime.startsWith('text/') || mime === 'application/json' || mime === 'image/svg+xml') {
        response.setResponseEncoding('utf-8');
      }
      response.setResponseHeader([
        { headerKey: 'Access-Control-Allow-Origin', headerValue: '*' },
        { headerKey: 'Cache-Control', headerValue: 'no-cache' }
      ]);
      response.setResponseData(buffer);
      return response;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'rawfile miss: %{public}s (%{public}s)', path, err.message);
      response.setResponseCode(404);
      response.setResponseMimeType('text/plain');
      response.setResponseEncoding('utf-8');
      response.setResponseData('not found');
      return response;
    }
  }

  build() {
    Stack() {
      Web({ src: LOCAL_ORIGIN + 'index.html', controller: this.controller })
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .fileAccess(true)
        .imageAccess(true)
        .onlineImageAccess(true)
        .databaseAccess(true)
        .mixedMode(MixedMode.All)
        .mediaPlayGestureAccess(false)
        .zoomAccess(false)
        .javaScriptOnDocumentStart([{
          script: this.queueCachePurgeScript,
          scriptRules: ['*']
        }])
        .onInterceptRequest((event: OnInterceptRequestEvent) => {
          const request = event.request;
          if (request === undefined) {
            return null;
          }
          const url: string = request.getRequestUrl();
          if (url.startsWith(LOCAL_ORIGIN + BRIDGE_PATH)) {
            // Web → 原生 的调用入口（同步 ack，异步结果回写）
            return this.bridgeResponse(url);
          }
          if (url.startsWith(LOCAL_ORIGIN + CHUNK_PATH)) {
            return this.chunkResponse(url);
          }
          if (url.startsWith(LOCAL_ORIGIN + MEDIA_PATH)) {
            let range: string = '';
            try {
              const hdrs: Array<webview.WebHeader> = request.getRequestHeader();
              for (const h of hdrs) {
                const key: string = h.headerKey === undefined ? '' : h.headerKey;
                if (key.toLowerCase() === 'range') {
                  range = h.headerValue === undefined ? '' : h.headerValue;
                }
              }
            } catch (error) {
              range = '';
            }
            return this.mediaResponse(url, range);
          }
          if (!url.startsWith(LOCAL_ORIGIN)) {
            // 外网图片 / 音频等：不拦，交给 ArkWeb 正常联网
            return null;
          }
          return this.buildResponse(url);
        })
        .onConsole((event: OnConsoleEvent) => {
          const message = event.message;
          if (message === undefined) {
            return false;
          }
          const text: string = message.getMessage();
          hilog.info(DOMAIN, TAG, 'console[%{public}d] %{public}s', message.getSourceId(),
            text.substring(0, 400));
          return false;
        })
        .onErrorReceive((event: OnErrorReceiveEvent) => {
          const info = event.error;
          if (info === undefined) {
            return;
          }
          hilog.error(DOMAIN, TAG, 'page error %{public}s: %{public}s',
            info.getErrorInfo(), info.getErrorCode() + '');
        })
        .onPageEnd(() => {
          this.firstFrameReady = true;
          hilog.info(DOMAIN, TAG, '%{public}s', 'web first page finished');
          // 冷启动时由实况窗/锁屏卡片拉起：等 Web 挂好监听再补推一次
          if (LaunchIntent.consumeOpenNowPlaying()) {
            setTimeout(() => {
              this.bridge.notifyOpenNowPlaying();
            }, 900);
          }
          // 冷启动时由桌面卡片按钮拉起：不再在这里定时补推（Web 播放器没就绪会丢），
          // 改由 BridgeDispatcher 在前端 addListener('mediaCommand') 的瞬间补推。
        })
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      if (!this.firstFrameReady) {
        Column() {
          LoadingProgress()
            .width(56)
            .height(56)
            .color('#8FA6FF')
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#0B1336')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B1336')
    // 让 ArkWeb 绘制到状态栏 / 手势条下方，配合窗口全屏布局实现边到边
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
