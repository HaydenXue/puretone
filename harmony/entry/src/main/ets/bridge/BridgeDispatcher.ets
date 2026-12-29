import { webview } from '@kit.ArkWeb';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeEmitter, BridgeRequest } from './BridgeTypes';
import { EchoSystemHandler } from './EchoSystemHandler';
import { EchoHttpHandler } from './EchoHttpHandler';
import { EchoPlayerHandler } from './EchoPlayerHandler';
import { LaunchIntent } from './LaunchIntent';

const DOMAIN: number = 0x0000;
const TAG: string = 'BridgeDispatcher';

/**
 * 插件路由器：把 Web 侧的 {plugin, method, options} 分发到对应原生处理器，
 * 再把结果 / 事件通过 runJavaScript 送回页面。
 *
 * 这里用"受理即返回 + 异步回写"的方式，是因为 javaScriptProxy 只能同步返回，
 * 而 preferences / http / AVPlayer 都是异步 API。
 */
export class BridgeDispatcher implements BridgeEmitter {
  private controller: webview.WebviewController | null = null;
  private context: common.UIAbilityContext | null = null;
  private system: EchoSystemHandler = new EchoSystemHandler();
  private http: EchoHttpHandler = new EchoHttpHandler();
  private player: EchoPlayerHandler = new EchoPlayerHandler();

  attach(controller: webview.WebviewController, context: common.UIAbilityContext): void {
    this.controller = controller;
    this.context = context;
    this.system.attach(context);
    this.system.setEmitter(this);
    this.http.setEmitter(this);
    this.player.attach(context, this);
  }

  /** 本地音乐排查埋点：只记相关方法，写进沙箱里的 bridge_calls.txt（诊断完可删） */
  private traceLocalAudio(method: string, options: Record<string, Object>): void {    if (!method.includes('LocalAudio') && !method.includes('scanLocal')
      && !method.includes('scanUploadFolder')) {
      return;
    }
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    try {
      const line: string = `${new Date().toISOString()} ${method} ${JSON.stringify(options)}\n`;
      const file = fs.openSync(`${ctx.filesDir}/bridge_calls.txt`,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(file.fd, line);
      fs.closeSync(file);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'trace failed: %{public}s', JSON.stringify(error));
    }
  }

  /** 记录本地音乐相关方法的返回值（截断，够判断结构即可） */
  private traceLocalAudioResult(method: string, result: string): void {
    if (!method.includes('LocalAudio') && !method.includes('scanLocal')
      && !method.includes('scanUploadFolder')) {
      return;
    }
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    try {
      const text: string = result.length > 600 ? `${result.substring(0, 600)}…` : result;
      const line: string = `  -> ${method} ${text}\n`;
      const file = fs.openSync(`${ctx.filesDir}/bridge_calls.txt`,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(file.fd, line);
      fs.closeSync(file);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'trace result failed: %{public}s', JSON.stringify(error));
    }
  }

  /** 同步受理，异步回写结果 */
  dispatch(payload: string): void {
    const request: BridgeRequest = JSON.parse(payload) as BridgeRequest;
    const options: Record<string, Object> = request.options ?? {};
    this.traceLocalAudio(request.method, options);
    this.maybeFlushCardCommand(request.plugin, request.method, options);
    if (request.plugin !== 'EchoHttp') {
      hilog.info(DOMAIN, TAG, 'dispatch %{public}s.%{public}s id=%{public}s',
        request.plugin, request.method, request.id);
    }
    this.handle(request, options).then((result: string) => {
      this.traceLocalAudioResult(request.method, result);
      this.resolve(request.id, true, result);
    }).catch((error: BusinessError) => {
      this.traceLocalAudioResult(request.method, `ERROR ${error.message}`);
      hilog.error(DOMAIN, TAG, '%{public}s.%{public}s failed: %{public}s',
        request.plugin, request.method, error.message);
      this.resolve(request.id, false, error.message);
    });
  }

  private async handle(request: BridgeRequest, options: Record<string, Object>): Promise<string> {
    switch (request.plugin) {
      case 'EchoSystem':
        return await this.system.handle(request.method, options);
      case 'EchoHttp':
        return await this.http.handle(request.method, options);
      case 'EchoPlayer':
        return await this.player.handle(request.method, options);
      case 'EchoWebAuth':
        // 2.9.0-beta.2 的官方音源内置安全登录窗口依赖 Android 原生 WebView 容器，
        // 鸿蒙这版先返回"当前环境不支持"，让前端走外部浏览器登录的旧路径。
        return '{"ok":false,"cancelled":true,"cookie":"","cookies":{},"error":"HarmonyOS 版暂不支持内置网页登录"}';
      default:
        throw new Error(`plugin "${request.plugin}" is not implemented on harmony`);
    }
  }

  /** 把异步结果回写到页面：window.__meluneResolve(id, ok, payloadJson) */
  private resolve(id: string, ok: boolean, payload: string): void {
    const controller = this.controller;
    if (controller === null) {
      return;
    }
    const script: string = `window.__meluneResolve && window.__meluneResolve(${JSON.stringify(id)}, ${ok}, ` +
      `${JSON.stringify(payload ?? '')});`;
    controller.runJavaScript(script).catch((error: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'resolve runJavaScript failed: %{public}s', error.message);
    });
  }

  /**
   * 桌面卡片冷启动补推：
   * 卡片点按拉起 App 时，命令存在 LaunchIntent 里；Web 播放器真正挂上
   * EchoPlayer.addListener('mediaCommand') 的这一刻才是能收命令的时机，这里就把它补推出去。
   * （之前用 onPageEnd + 1.2s 定时推，Web 播放器没就绪就丢，表现为“App 起来了但没播”。）
   */
  private maybeFlushCardCommand(plugin: string, method: string, options: Record<string, Object>): void {
    if (plugin !== 'EchoPlayer' || method !== 'addListener') {
      return;
    }
    const name: Object | undefined = options['eventName'];
    if (name === undefined || String(name) !== 'mediaCommand') {
      return;
    }
    const command: string = LaunchIntent.consumeCardCommand();
    if (command.length === 0) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'flush pending card command %{public}s', command);
    // 让前端先把回调登记进 listeners，再推事件
    setTimeout(() => {
      this.emit('EchoPlayer', 'mediaCommand', JSON.stringify({ command: command }));
    }, 80);
  }

  /** 窗口尺寸 / 安全区变化后，把最新的 insets 推给 Web */
  refreshInsets(): void {
    this.system.pushInsets();
  }

  /** 原生事件推送：window.__meluneEmit(plugin, event, payloadJson) */
  emit(plugin: string, event: string, payload: string): void {
    const controller = this.controller;
    if (controller === null) {
      return;
    }
    const script: string = `window.__meluneEmit && window.__meluneEmit(${JSON.stringify(plugin)}, ` +
      `${JSON.stringify(event)}, ${JSON.stringify(payload ?? '{}')});`;
    controller.runJavaScript(script).catch((error: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'emit runJavaScript failed: %{public}s', error.message);
    });
  }
}
