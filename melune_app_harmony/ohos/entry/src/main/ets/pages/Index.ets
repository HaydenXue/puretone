
import common from '@ohos.app.ability.common';
import { FlutterPage } from '@ohos/flutter_ohos'
import { webview } from '@kit.ArkWeb';
import { MeluneLxRuntime } from '../plugins/MeluneLxRuntime';
import { MelunePluginRuntime } from '../plugins/MelunePluginRuntime';
import { BootProbe } from '../boot/BootProbe';
import { MeluneEngineRef } from '../engine/MeluneEngineRef';

let storage = LocalStorage.getShared()
const EVENT_BACK_PRESS = 'EVENT_BACK_PRESS'

/**
 * 隐藏 JS 沙箱（洛雪 .js / 插件 .js）延后创建的等待时长。
 * 两个 WebView 初始化 + 各自加载 rawfile 页面，在首帧阶段是纯开销：
 * 首个 Flutter 帧根本不需要它们，而 Dart 侧 `boot()` 会等 sandbox ready（8s 超时），
 * 所以延迟 1.2s 建沙箱对取址链路零影响，换启动首帧更快。
 */
const SANDBOX_DELAY_MS = 1200

@Entry(storage)
@Component
struct Index {
  private context = getContext(this) as common.UIAbilityContext
  @LocalStorageLink('viewId') viewId: string = "";
  /** 回前台时由 EntryAbility 递增：换 if 分支把 FlutterPage 重挂一次，逼 XComponent 重建 surface */
  @StorageLink('flutterSurfaceEpoch') surfaceEpoch: number = 0;
  /** 隐藏 JS 沙箱是否已到创建时机（首个 Flutter 帧之后才置 true） */
  @State sandboxReady: boolean = false;
  /** 洛雪/插件 .js 的隐藏 JS 沙箱：1vp 大小、几乎全透明，只负责跑脚本 */
  private lxController: webview.WebviewController = new webview.WebviewController();
  private lxRuntime: MeluneLxRuntime = MeluneLxRuntime.instance();
  /** 第三方插件（melune-ext/v1）的隐藏 JS 沙箱 */
  private pluginController: webview.WebviewController = new webview.WebviewController();
  private pluginRuntime: MelunePluginRuntime = MelunePluginRuntime.instance();

  aboutToAppear(): void {
    if (BootProbe.indexMs === 0) {
      BootProbe.indexMs = Date.now();
    }
    setTimeout(() => {
      this.sandboxReady = true;
    }, SANDBOX_DELAY_MS);
  }

  build() {
    Stack() {
      Column() {
        if (this.surfaceEpoch % 2 === 0) {
          FlutterPage({ viewId: this.viewId })
        } else {
          FlutterPage({ viewId: this.viewId })
        }
      }

      if (this.sandboxReady) {
        Web({ src: 'resource://rawfile/lx_host.html', controller: this.lxController })
          .width(1)
          .height(1)
          .opacity(0.01)
          .hitTestBehavior(HitTestMode.None)
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .javaScriptProxy({
            object: this.lxRuntime.proxyObject(),
            name: 'meluneLx',
            methodList: MeluneLxRuntime.getProxyMethods(),
            controller: this.lxController
          })
          .onControllerAttached(() => {
            BootProbe.webLxMs = Date.now();
            this.lxRuntime.attachController(this.lxController);
          })
          .onPageEnd(() => {
            this.lxRuntime.onPageReady();
          })

        Web({ src: 'resource://rawfile/plugin_host.html', controller: this.pluginController })
          .width(1)
          .height(1)
          .opacity(0.01)
          .hitTestBehavior(HitTestMode.None)
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .javaScriptProxy({
            object: this.pluginRuntime.proxyObject(),
            name: 'melunePlugin',
            methodList: MelunePluginRuntime.getProxyMethods(),
            controller: this.pluginController
          })
          .onControllerAttached(() => {
            BootProbe.webPluginMs = Date.now();
            this.pluginRuntime.attachController(this.pluginController);
          })
          .onPageEnd(() => {
            this.pluginRuntime.onPageReady();
          })
      }
    }
    .width('100%')
    .height('100%')
  }

  /**
   * 系统返回键与左右边缘返回手势都走这里。
   * 之前只 emit 一个没人监听的 EVENT_BACK_PRESS 就 return true，等于把返回键彻底吞掉：
   * 播放页关不掉、首页双击退桌面失效。现在交给 Flutter 引擎的 NavigationChannel，
   * 由 Dart 侧的 Navigator / PopScope 决定「关播放页 / 关浮层 / 退到桌面」。
   */
  onBackPress(): boolean {
    if (MeluneEngineRef.popRoute()) {
      return true
    }
    this.context.eventHub.emit(EVENT_BACK_PRESS)
    return true
  }
}
