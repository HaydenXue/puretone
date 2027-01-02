import { MethodCall, MethodChannel, FlutterEngine } from '@ohos/flutter_ohos';
import { MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import { MethodCallHandler } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import { webview } from '@kit.ArkWeb';
import { http } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG: string = 'MelunePlugin';

/**
 * 第三方插件（melune-ext/v1）的宿主运行时。
 *
 * Dart 侧 MelunePluginHub 早就有完整实现，只是原生侧一直缺 `plugin_js` 通道，
 * 于是所有 invokeMethod 都落成 MissingPluginException。这里补上：
 *  - 用 ArkWeb 隐藏页当 JS 沙箱（脚本在 plugin_host.html 的 __phLoad 里 eval）
 *  - 插件的 ctx 由沙箱内的 shim 提供，异步能力通过 javaScriptProxy 回到 ArkTS，
 *    再经 MethodChannel 转发 Dart 的 hostBridgeCall（那一侧已经实现了全部宿主 API）
 *  - 插件注册的 panel / audioResolver / searchProvider 留在沙箱里，按需回调
 */
const CHANNEL: string = 'com.xhd2005.puretone.v3/plugin_js';

class PluginJsProxy {
  private owner: MelunePluginRuntime;

  constructor(owner: MelunePluginRuntime) {
    this.owner = owner;
  }

  log(pluginId: string, level: string, msg: string): string {
    hilog.info(0x0D00, TAG, `js[${pluginId}][${level}] %{public}s`, msg);
    return '1';
  }

  hostCall(token: string, pluginId: string, method: string, argsJson: string): string {
    this.owner.forwardHostCall(token, pluginId, method, argsJson);
    return '1';
  }

  http(token: string, pluginId: string, url: string, method: string, headersJson: string,
    body: string, timeoutMs: number): string {
    this.owner.startHttp(token, url, method, headersJson, body, timeoutMs);
    return '1';
  }

  storageGet(token: string, pluginId: string, key: string): string {
    this.owner.pushStorageValue(token, pluginId, key);
    return '1';
  }

  storageSet(pluginId: string, key: string, valueJson: string): string {
    this.owner.writeStorageValue(pluginId, key, valueJson);
    return '1';
  }

  storageKeys(token: string, pluginId: string): string {
    this.owner.pushStorageKeys(token, pluginId);
    return '1';
  }

  result(callId: string, json: string): string {
    this.owner.resolvePending(callId, json);
    return '1';
  }
}

export class MelunePluginRuntime {
  static shared: MelunePluginRuntime | undefined = undefined;

  private engine: FlutterEngine | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private controller: webview.WebviewController | undefined = undefined;
  private methodChannel: MethodChannel | undefined = undefined;
  private proxy: PluginJsProxy = new PluginJsProxy(this);
  private pageReady: boolean = false;
  private bootWaiters: ((ready: boolean) => void)[] = [];
  private readonly readyTimeoutMs: number = 8000;
  private pending: Map<string, (json: string) => void> = new Map<string, (json: string) => void>();
  private callSeq: number = 0;

  static getProxyMethods(): string[] {
    return ['log', 'hostCall', 'http', 'storageGet', 'storageSet', 'storageKeys', 'result'];
  }

  static instance(): MelunePluginRuntime {
    if (MelunePluginRuntime.shared === undefined) {
      MelunePluginRuntime.shared = new MelunePluginRuntime();
    }
    return MelunePluginRuntime.shared;
  }

  proxyObject(): PluginJsProxy {
    return this.proxy;
  }

  attachController(controller: webview.WebviewController): void {
    this.controller = controller;
    hilog.info(0x0D00, TAG, 'plugin sandbox controller attached');
  }

  onPageReady(): void {
    if (this.pageReady) {
      return;
    }
    this.pageReady = true;
    hilog.info(0x0D00, TAG, 'plugin sandbox page ready');
    const waiters = this.bootWaiters;
    this.bootWaiters = [];
    for (let i = 0; i < waiters.length; i++) {
      waiters[i](true);
    }
  }

  register(engine: FlutterEngine, context: common.UIAbilityContext): void {
    this.engine = engine;
    this.context = context;
    const messenger = engine.getDartExecutor().getBinaryMessenger();
    const handler: MethodCallHandler = {
      onMethodCall: (call: MethodCall, result: MethodResult) => {
        this.dispatch(call, result);
      }
    };
    this.methodChannel = new MethodChannel(messenger, CHANNEL);
    this.methodChannel.setMethodCallHandler(handler);
    hilog.info(0x0D00, TAG, 'plugin channel registered');
  }

  /* ------------------------------ 通道分发 ------------------------------ */

  private dispatch(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'loadPlugin':
        this.handleLoad(call, result);
        return;
      case 'unloadPlugin':
        this.handleUnload(call, result);
        return;
      case 'updateRuntimeSnapshot':
        this.handleSnapshot(call, result);
        return;
      case 'runLaunchHooks':
        this.evalScript('window.__phRunLaunchHooks && window.__phRunLaunchHooks()');
        result.success(true);
        return;
      case 'dispatchTrackChange':
        this.handleTrackChange(call, result);
        return;
      case 'dispatchAuthLogin':
      case 'dispatchDownloadProgress':
        result.success(true);
        return;
      case 'resolveAudio':
        this.handleResolveAudio(call, result);
        return;
      case 'resolveAudioCandidate':
        this.handleResolveCandidate(call, result);
        return;
      case 'searchAudioCandidates':
        this.handleSearchCandidates(call, result);
        return;
      case 'searchPluginTracks':
        this.handleSearchTracks(call, result);
        return;
      case 'provideLyrics':
        this.handleProvideLyrics(call, result);
        return;
      case 'filterLyrics':
        this.handleFilterLyrics(call, result);
        return;
      case 'renderPanel':
        this.handleRenderPanel(call, result);
        return;
      case 'invokePanelAction':
        this.handlePanelAction(call, result);
        return;
      default:
        result.success(null);
        return;
    }
  }

  private strArg(call: MethodCall, key: string, fallback: string): string {
    const v: ESObject = call.argument(key);
    return v === undefined || v === null ? fallback : `${v}`;
  }

  private boolArg(call: MethodCall, key: string, fallback: boolean): boolean {
    const v: ESObject = call.argument(key);
    if (v === undefined || v === null) {
      return fallback;
    }
    return v === true || `${v}` === 'true';
  }

  private intArg(call: MethodCall, key: string, fallback: number): number {
    const v: ESObject = call.argument(key);
    if (v === undefined || v === null) {
      return fallback;
    }
    const n = Number(`${v}`);
    return Number.isFinite(n) ? n : fallback;
  }

  /** Dart 传进来的插件 id 列表（JSON 字符串数组），手写解析避开 JSON.parse 的 any 限制 */
  private pluginIdsArg(call: MethodCall, key: string): string[] {
    return this.parseJsonStringArray(this.strArg(call, key, '[]'));
  }

  private parseJsonStringArray(raw: string): string[] {
    const out: string[] = [];
    let i = 0;
    while (i < raw.length) {
      if (raw.charAt(i) === '"') {
        let j = i + 1;
        let val = '';
        while (j < raw.length) {
          const c = raw.charAt(j);
          if (c === '\\') {
            if (j + 1 < raw.length) {
              val += raw.charAt(j + 1);
            }
            j += 2;
            continue;
          }
          if (c === '"') {
            break;
          }
          val += c;
          j += 1;
        }
        if (val.length > 0) {
          out.push(val);
        }
        i = j + 1;
      } else {
        i += 1;
      }
    }
    return out;
  }

  /** 在候选里挑一个：优先显式 pluginId，其次优先级列表里的顺序 */
  private pickPlugin(ids: string[], preferred: string, priorityRaw: string): string {
    if (preferred.length > 0) {
      return preferred;
    }
    const order = this.parseJsonStringArray(priorityRaw);
    for (let i = 0; i < order.length; i++) {
      if (ids.indexOf(order[i]) >= 0) {
        return order[i];
      }
    }
    return ids.length > 0 ? ids[0] : '';
  }

  private handleLoad(call: MethodCall, result: MethodResult): void {
    const pluginId = this.strArg(call, 'id', '');
    const code = this.strArg(call, 'code', '');
    if (pluginId.length === 0 || code.length === 0) {
      result.success(JSON.stringify({ 'loaded': false, 'error': 'empty plugin code' }));
      return;
    }
    const callId = this.nextCallId();
    this.awaitJs(callId, 20000).then((json: string) => {
      const brief = json.length > 240 ? json.substring(0, 240) : json;
      hilog.info(0x0D00, TAG, `loadPlugin %{public}s -> %{public}s`, pluginId, brief);
      result.success(json);
    });
    this.evalScript(`window.__phLoad(${this.jsString(pluginId)}, ${this.jsString(this.base64(code))}, ${this.jsString(callId)})`);
  }

  private handleUnload(call: MethodCall, result: MethodResult): void {
    const pluginId = this.strArg(call, 'id', '');
    if (pluginId.length > 0) {
      this.evalScript(`window.__phUnload && window.__phUnload(${this.jsString(pluginId)})`);
    }
    result.success(true);
  }

  private handleSnapshot(call: MethodCall, result: MethodResult): void {
    const account = this.strArg(call, 'activeAccountJson', 'null');
    const accounts = this.strArg(call, 'accountsJson', '[]');
    const track = this.strArg(call, 'currentTrackJson', 'null');
    const playing = this.boolArg(call, 'isPlaying', false);
    const json = `{"account":${account},"accounts":${accounts},"track":${track},"isPlaying":${playing}}`;
    this.evalScript(`window.__phSetSnapshot && window.__phSetSnapshot(${json})`);
    result.success(true);
  }

  private handleTrackChange(call: MethodCall, result: MethodResult): void {
    const track = this.strArg(call, 'trackJson', 'null');
    this.evalScript(`window.__phTrackChange && window.__phTrackChange({"track":${track}})`);
    result.success(true);
  }

  private handleResolveAudio(call: MethodCall, result: MethodResult): void {
    const ids = this.pluginIdsArg(call, 'pluginIdsJson');
    const target = this.pickPlugin(ids, this.strArg(call, 'pluginId', ''),
      this.strArg(call, 'priorityOrderJson', '[]'));
    if (target.length === 0) {
      result.success('null');
      return;
    }
    const songJson = this.strArg(call, 'songJson', '{}');
    const quality = this.strArg(call, 'quality', '128k');
    const callId = this.nextCallId();
    this.awaitJs(callId, 30000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phResolveAudio && window.__phResolveAudio(${this.jsString(target)}, ` +
      `${this.jsString(songJson)}, ${this.jsString(quality)}, ${this.jsString(callId)})`);
  }

  private handleResolveCandidate(call: MethodCall, result: MethodResult): void {
    const pluginId = this.strArg(call, 'pluginId', '');
    if (pluginId.length === 0) {
      result.success('null');
      return;
    }
    const candidateJson = this.strArg(call, 'candidateJson', '{}');
    const quality = this.strArg(call, 'quality', '128k');
    const callId = this.nextCallId();
    this.awaitJs(callId, 30000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phResolveCandidate && window.__phResolveCandidate(${this.jsString(pluginId)}, ` +
      `${this.jsString(candidateJson)}, ${this.jsString(quality)}, ${this.jsString(callId)})`);
  }

  private handleSearchCandidates(call: MethodCall, result: MethodResult): void {
    const ids = this.pluginIdsArg(call, 'pluginIdsJson');
    if (ids.length === 0) {
      result.success('{"candidates":[]}');
      return;
    }
    const songJson = this.strArg(call, 'songJson', '{}');
    const quality = this.strArg(call, 'quality', '128k');
    const callId = this.nextCallId();
    this.awaitJs(callId, 25000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phSearchCandidates && window.__phSearchCandidates(${this.jsString(ids[0])}, ` +
      `${this.jsString(songJson)}, ${this.jsString(quality)}, ${this.jsString(callId)})`);
  }

  private handleSearchTracks(call: MethodCall, result: MethodResult): void {
    const ids = this.pluginIdsArg(call, 'pluginIdsJson');
    const preferred = this.strArg(call, 'pluginId', '');
    const target = preferred.length > 0 ? preferred : (ids.length > 0 ? ids[0] : '');
    if (target.length === 0) {
      result.success('{"songs":[]}');
      return;
    }
    const query = this.strArg(call, 'query', '');
    const page = this.intArg(call, 'page', 1);
    const pageSize = this.intArg(call, 'pageSize', 25);
    const callId = this.nextCallId();
    this.awaitJs(callId, 25000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phSearchTracks && window.__phSearchTracks(${this.jsString(target)}, ` +
      `${this.jsString(query)}, ${page}, ${pageSize}, ${this.jsString(callId)})`);
  }

  private handleProvideLyrics(call: MethodCall, result: MethodResult): void {
    const ids = this.pluginIdsArg(call, 'pluginIdsJson');
    if (ids.length === 0) {
      result.success('null');
      return;
    }
    const songJson = this.strArg(call, 'songJson', '{}');
    const callId = this.nextCallId();
    this.awaitJs(callId, 20000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phProvideLyric && window.__phProvideLyric(${this.jsString(ids[0])}, ` +
      `${this.jsString(songJson)}, ${this.jsString(callId)})`);
  }

  private handleFilterLyrics(call: MethodCall, result: MethodResult): void {
    const ids = this.pluginIdsArg(call, 'pluginIdsJson');
    if (ids.length === 0) {
      result.success('null');
      return;
    }
    const songJson = this.strArg(call, 'songJson', '{}');
    const lyricsJson = this.strArg(call, 'lyricsJson', '{}');
    const callId = this.nextCallId();
    this.awaitJs(callId, 20000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phFilterLyric && window.__phFilterLyric(${this.jsString(ids[0])}, ` +
      `${this.jsString(songJson)}, ${this.jsString(lyricsJson)}, ${this.jsString(callId)})`);
  }

  private handleRenderPanel(call: MethodCall, result: MethodResult): void {
    const pluginId = this.strArg(call, 'id', '');
    if (pluginId.length === 0) {
      result.success('null');
      return;
    }
    const callId = this.nextCallId();
    this.awaitJs(callId, 25000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(`window.__phRenderPanel && window.__phRenderPanel(${this.jsString(pluginId)}, ${this.jsString(callId)})`);
  }

  private handlePanelAction(call: MethodCall, result: MethodResult): void {
    const pluginId = this.strArg(call, 'id', '');
    const action = this.strArg(call, 'action', '');
    const payloadJson = this.strArg(call, 'payloadJson', '{}');
    if (pluginId.length === 0) {
      result.success('null');
      return;
    }
    const callId = this.nextCallId();
    this.awaitJs(callId, 20000).then((json: string) => {
      result.success(json);
    });
    this.evalScript(
      `window.__phPanelAction && window.__phPanelAction(${this.jsString(pluginId)}, ` +
      `${this.jsString(action)}, ${this.jsString(payloadJson)}, ${this.jsString(callId)})`);
  }

  /* ------------------------------ 宿主转发 ------------------------------ */

  forwardHostCall(token: string, pluginId: string, method: string, argsJson: string): void {
    const channel = this.methodChannel;
    if (channel === undefined) {
      this.pushEvent({ 'kind': 'host', 'token': token, 'ok': false, 'error': 'channel missing' });
      return;
    }
    const args: Record<string, Object> = {
      'pluginId': pluginId,
      'method': method,
      'argsJson': argsJson
    };
    const reply: MethodResult = {
      success: (res: ESObject) => {
        let data = 'null';
        try {
          if (res !== undefined && res !== null) {
            data = this.toJsonText(res);
          }
        } catch (e) {
          data = 'null';
        }
        this.pushEvent({ 'kind': 'host', 'token': token, 'ok': true, 'data': data });
      },
      error: (code: string, message: string, details: ESObject) => {
        hilog.warn(0x0D00, TAG, `host call ${method} error ${code}`);
        this.pushEvent({ 'kind': 'host', 'token': token, 'ok': false, 'error': `${code}` });
      },
      notImplemented: () => {
        this.pushEvent({ 'kind': 'host', 'token': token, 'ok': true, 'data': 'null' });
      }
    };
    channel.invokeMethod('hostBridgeCall', args, reply);
  }

  startHttp(token: string, url: string, method: string, headersJson: string, body: string, timeoutMs: number): void {
    if (url.length === 0) {
      this.pushHttp(token, 0, '', '{}', 'empty url');
      return;
    }
    let headers: Record<string, string> = {};
    try {
      headers = JSON.parse(headersJson.length > 0 ? headersJson : '{}') as Record<string, string>;
    } catch (e) {
      headers = {};
    }
    const req = http.createHttp();
    const options: http.HttpRequestOptions = {
      method: method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: headers,
      extraData: body.length > 0 ? body : undefined,
      expectDataType: http.HttpDataType.STRING,
      readTimeout: timeoutMs > 0 ? timeoutMs : 15000,
      connectTimeout: 12000
    };
    req.request(url, options).then((resp: http.HttpResponse) => {
      let text = '';
      try {
        text = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      } catch (e) {
        text = '';
      }
      hilog.info(0x0D00, TAG, `http ${method} ${url} -> ${resp.responseCode} len=${text.length}`);
      this.pushHttp(token, resp.responseCode as number, text, JSON.stringify(resp.header), '');
      req.destroy();
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `http ${method} failed ${e.code}`);
      this.pushHttp(token, 0, '', '{}', `${e.code}`);
      req.destroy();
    });
  }

  private pushHttp(token: string, status: number, body: string, headersJson: string, error: string): void {
    this.pushEvent({
      'kind': 'http',
      'token': token,
      'status': status,
      'body': body,
      'headers': headersJson,
      'error': error
    });
  }

  /* ------------------------------ 插件存储 ------------------------------ */

  private storageDir(): string {
    const ctx = this.context;
    const base = ctx === undefined ? '' : ctx.filesDir;
    const dir = `${base}/plugin_storage`;
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir, true);
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'storage dir create failed');
    }
    return dir;
  }

  private safeName(pluginId: string, key: string): string {
    const raw = `${pluginId}__${key}`;
    let out = '';
    for (let i = 0; i < raw.length; i++) {
      const c = raw.charCodeAt(i);
      const ok = (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c === 46 || c === 45;
      out += ok ? raw.charAt(i) : '_';
    }
    return out;
  }

  pushStorageValue(token: string, pluginId: string, key: string): void {
    let data = 'null';
    try {
      const path = `${this.storageDir()}/${this.safeName(pluginId, key)}.json`;
      if (fs.accessSync(path)) {
        data = fs.readTextSync(path);
      }
    } catch (e) {
      data = 'null';
    }
    this.pushEvent({ 'kind': 'storage', 'token': token, 'data': data });
  }

  writeStorageValue(pluginId: string, key: string, valueJson: string): void {
    try {
      const path = `${this.storageDir()}/${this.safeName(pluginId, key)}.json`;
      if (valueJson === 'null' || valueJson.length === 0) {
        if (fs.accessSync(path)) {
          fs.unlinkSync(path);
        }
        return;
      }
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, valueJson);
      fs.closeSync(file);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'storage write failed');
    }
  }

  pushStorageKeys(token: string, pluginId: string): void {
    const keys: string[] = [];
    try {
      const dir = this.storageDir();
      const names = fs.listFileSync(dir);
      const prefix = this.safeName(pluginId, '');
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        if (name.startsWith(prefix) && name.endsWith('.json')) {
          keys.push(name.substring(prefix.length, name.length - 5));
        }
      }
    } catch (e) {
      // 空目录就是没有 key
    }
    this.pushEvent({ 'kind': 'storage', 'token': token, 'data': JSON.stringify(keys) });
  }

  /* ------------------------------ JS 交互底层 ------------------------------ */

  private nextCallId(): string {
    this.callSeq += 1;
    return `c${this.callSeq}`;
  }

  private awaitJs(callId: string, timeoutMs: number): Promise<string> {
    return new Promise<string>((resolve: (json: string) => void) => {
      let settled = false;
      this.pending.set(callId, (json: string) => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(json);
      });
      setTimeout(() => {
        if (!settled && this.pending.has(callId)) {
          this.pending.delete(callId);
          settled = true;
          resolve('null');
        }
      }, timeoutMs);
    });
  }

  resolvePending(callId: string, json: string): void {
    const cb = this.pending.get(callId);
    if (cb === undefined) {
      return;
    }
    this.pending.delete(callId);
    cb(json);
  }

  private pushEvent(payload: Record<string, Object>): void {
    const controller = this.controller;
    if (controller === undefined) {
      return;
    }
    let json = '{}';
    try {
      json = JSON.stringify(payload);
    } catch (e) {
      return;
    }
    try {
      controller.runJavaScript(`window.__phEvent && window.__phEvent(${json})`);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'push event threw');
    }
  }

  private evalScript(script: string): void {
    const controller = this.controller;
    if (controller === undefined) {
      hilog.warn(0x0D00, TAG, 'sandbox not ready, drop script');
      return;
    }
    try {
      controller.runJavaScript(script);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'eval script threw');
    }
  }

  private jsString(value: string): string {
    let out = '""';
    try {
      out = JSON.stringify(value);
    } catch (e) {
      out = '""';
    }
    return out;
  }

  private base64(text: string): string {
    try {
      const encoder = new util.TextEncoder();
      const bytes = encoder.encodeInto(text);
      const helper = new util.Base64Helper();
      return helper.encodeToStringSync(bytes);
    } catch (e) {
      return '';
    }
  }

  /** Dart 回来的值可能是 Map / Array / 基础类型，统一转成 JSON 文本 */
  private toJsonText(value: ESObject): string {
    try {
      return JSON.stringify(value);
    } catch (e) {
      return 'null';
    }
  }
}
