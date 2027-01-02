import { MethodCall, MethodChannel, FlutterEngine } from '@ohos/flutter_ohos';
import { MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import { MethodCallHandler } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import { webview } from '@kit.ArkWeb';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG: string = 'MeluneLx';

/**
 * 洛雪（LX）自定义源 / 插件 .js 的鸿蒙宿主。
 *
 * 鸿蒙 ArkTS 没有公开的 JS 引擎 API，这里借 ArkWeb 的隐藏 Web 组件当沙箱：
 * Dart 把 shim 与脚本灌进去（eval），脚本里的 `meluneLx.http(...)` 是同步调用
 * ArkTS 方法（javaScriptProxy），ArkTS 在原生侧发 HTTP，回来再用
 * runJavaScript 把结果塞回 JS；需要回调 Dart 的结果走 MethodChannel 反向上报。
 */
const CHANNEL: string = 'com.xhd2005.puretone.v3/lx_js';

class LxJsProxy {
  private owner: MeluneLxRuntime;

  constructor(owner: MeluneLxRuntime) {
    this.owner = owner;
  }

  /** JS → ArkTS 同步入口：发 HTTP，结果异步塞回 window.__lxHttpDone */
  http(id: string, url: string, method: string, headersJson: string, body: string, timeoutMs: number): string {
    this.owner.startHttp(id, url, method, headersJson, body, timeoutMs);
    return '1';
  }

  /** JS 里的异步结果（取址/歌词等）反向上报给 Dart */
  result(callId: string, json: string): string {
    this.owner.postResult(callId, json);
    return '1';
  }

  log(level: string, msg: string): string {
    hilog.info(0x0D00, TAG, `js[${level}] %{public}s`, msg);
    return '1';
  }
}

export class MeluneLxRuntime {
  static shared: MeluneLxRuntime | undefined = undefined;

  private engine: FlutterEngine | undefined = undefined;
  private controller: webview.WebviewController | undefined = undefined;
  private methodChannel: MethodChannel | undefined = undefined;
  private proxy: LxJsProxy = new LxJsProxy(this);
  private pageReady: boolean = false;
  private bootWaiters: ((ready: boolean) => void)[] = [];
  private readonly readyTimeoutMs: number = 8000;

  static getProxyMethods(): string[] {
    return ['http', 'result', 'log'];
  }

  static instance(): MeluneLxRuntime {
    if (MeluneLxRuntime.shared === undefined) {
      MeluneLxRuntime.shared = new MeluneLxRuntime();
    }
    return MeluneLxRuntime.shared;
  }

  proxyObject(): LxJsProxy {
    return this.proxy;
  }

  attachController(controller: webview.WebviewController): void {
    this.controller = controller;
    hilog.info(0x0D00, TAG, 'controller attached');
  }

  onPageReady(): void {
    if (this.pageReady) {
      return;
    }
    this.pageReady = true;
    hilog.info(0x0D00, TAG, 'sandbox page ready');
    const waiters = this.bootWaiters;
    this.bootWaiters = [];
    for (let i = 0; i < waiters.length; i++) {
      waiters[i](true);
    }
  }

  register(engine: FlutterEngine): void {
    this.engine = engine;
    const messenger = engine.getDartExecutor().getBinaryMessenger();
    const handler: MethodCallHandler = {
      onMethodCall: (call: MethodCall, result: MethodResult) => {
        this.dispatch(call, result);
      }
    };
    this.methodChannel = new MethodChannel(messenger, CHANNEL);
    this.methodChannel.setMethodCallHandler(handler);
    hilog.info(0x0D00, TAG, 'lx channel registered');
  }

  private dispatch(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'boot':
        this.waitReady().then((ready: boolean) => {
          result.success({ 'ready': ready });
        });
        return;
      case 'eval':
        this.evalScript(this.strArg(call, 'code', ''), result);
        return;
      case 'clear':
        this.evalScript('window.__lxReset && window.__lxReset()', result);
        return;
      default:
        result.success({ 'ready': this.pageReady });
        return;
    }
  }

  private strArg(call: MethodCall, key: string, fallback: string): string {
    const v: ESObject = call.argument(key);
    return v === undefined || v === null ? fallback : `${v}`;
  }

  private waitReady(): Promise<boolean> {
    if (this.pageReady && this.controller !== undefined) {
      return Promise.resolve(true);
    }
    return new Promise<boolean>((resolve) => {
      let settled = false;
      const done = (ok: boolean) => {
        if (settled) {
          return;
        }
        settled = true;
        resolve(ok);
      };
      this.bootWaiters.push(done);
      setTimeout(() => {
        done(this.pageReady && this.controller !== undefined);
      }, this.readyTimeoutMs);
    });
  }

  private evalScript(code: string, result: MethodResult): void {
    if (this.controller === undefined) {
      result.success({ 'ok': false, 'error': 'sandbox not ready' });
      return;
    }
    try {
      this.controller.runJavaScriptExt(code).then((jsResult: ESObject) => {
        let text: string = '';
        try {
          text = jsResult.getString();
        } catch (e) {
          text = '';
        }
        result.success({ 'ok': true, 'result': text });
      }).catch((e: BusinessError) => {
        hilog.error(0x0D00, TAG, `eval failed ${e.code}`);
        result.success({ 'ok': false, 'error': `${e.code}` });
      });
    } catch (e) {
      result.success({ 'ok': false, 'error': 'eval threw' });
    }
  }

  /** Dart 侧的异步结果：进来一次 HTTP，回来一次 window.__lxHttpDone */
  startHttp(id: string, url: string, method: string, headersJson: string,
    body: string, timeoutMs: number): void {
    if (url.length === 0) {
      this.pushHttpDone(id, 0, '', '', 'empty url');
      return;
    }
    let headers: Record<string, string> = {};
    try {
      const parsed = JSON.parse(headersJson.length > 0 ? headersJson : '{}') as Record<string, string>;
      headers = parsed;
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
      connectTimeout: 10000
    };
    req.request(url, options).then((resp: http.HttpResponse) => {
      let text: string = '';
      try {
        text = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      } catch (e) {
        text = `${resp.result}`;
      }
      hilog.info(0x0D00, TAG, `http ${method} ${url} -> ${resp.responseCode} len=${text.length}`);
      this.pushHttpDone(id, resp.responseCode as number, text, JSON.stringify(resp.header), '');
      req.destroy();
    }).catch((e: BusinessError) => {
      hilog.error(0x0D00, TAG, `http ${method} ${url} failed code=${e.code} msg=${e.message}`);
      this.pushHttpDone(id, 0, '', '{}', `${e.code}`);
      req.destroy();
    });
  }

  private pushHttpDone(id: string, status: number, body: string, headersJson: string, error: string): void {
    if (this.controller === undefined) {
      return;
    }
    const payload = JSON.stringify({
      'id': id,
      'status': status,
      'body': body,
      'headers': headersJson,
      'error': error
    });
    // 用 JSON.parse 反序列化注入，避免正文里的引号/换行把脚本写坏
    const script = `window.__lxHttpDone && window.__lxHttpDone(${payload})`;
    try {
      this.controller.runJavaScript(script);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'push http threw');
    }
  }

  postResult(callId: string, json: string): void {
    if (this.methodChannel === undefined) {
      return;
    }
    try {
      this.methodChannel.invokeMethod('lxEvent', { 'callId': callId, 'result': json });
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'post result to dart failed');
    }
  }
}
