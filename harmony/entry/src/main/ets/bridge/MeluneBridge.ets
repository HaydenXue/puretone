import { webview } from '@kit.ArkWeb';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeAck } from './BridgeTypes';
import { BridgeDispatcher } from './BridgeDispatcher';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneBridge';

/**
 * 暴露给 Web 的 JavaScript 代理对象。
 *
 * ArkWeb 的 javaScriptProxy 会把 methodList 中列出的方法挂到
 * window.meluneBridge 上，且只支持同步返回。所以这里只做"受理"，
 * 真正的结果由 BridgeDispatcher 通过 runJavaScript 回调 __meluneResolve 送回。
 */
export class MeluneBridge {
  private dispatcher: BridgeDispatcher = new BridgeDispatcher();

  attach(controller: webview.WebviewController, context: common.UIAbilityContext): void {
    this.dispatcher.attach(controller, context);
  }

  /** Web 侧唯一入口：window.meluneBridge.invoke(jsonString) */
  invoke(payload: string): string {
    try {
      this.dispatcher.dispatch(payload);
      const ack: BridgeAck = { ok: true };
      return JSON.stringify(ack);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'invoke failed: %{public}s', err.message);
      const ack: BridgeAck = { ok: false, error: err.message };
      return JSON.stringify(ack);
    }
  }

  /**
   * 系统深浅色变化推送：对应前端 EchoSystem.addListener('systemAppearanceChange')。
   * 页面里 appearance='system' 时会在收到事件后立刻切换主题。
   */
  notifyAppearance(isDark: boolean): void {
    this.dispatcher.emit('EchoSystem', 'systemAppearanceChange', JSON.stringify({ isDark: isDark }));
  }

  /**
   * 侧滑返回 / 返回键转发给 Web。
   *
   * 前端 App.vue 里已有完整的分层返回逻辑：先关弹层、再退页面路由，
   * 栈底才 moveAbilityToBackground。原生只要把事件递过去，不要自己 terminateSelf，
   * 否则用户在任何二级页面侧滑都会直接掉回桌面（这就是之前的 bug）。
   */
  notifyHardwareBack(): void {
    this.dispatcher.emit('EchoSystem', 'hardwareBack', '{}');
  }

  /**
   * 实况窗 / 锁屏卡片被点击 → 拉起 App 并进入播放页（歌词 + 控件）。
   * 对应前端 App.vue 的 echoSystem.onOpenNowPlayingIntent 监听。
   */
  notifyOpenNowPlaying(): void {
    this.dispatcher.emit('EchoSystem', 'openNowPlayingIntent', '{}');
  }

  /**
   * 桌面卡片按钮 → 播放器命令（next / previous / play / pause / toggle）。
   *
   * 卡片进程里没有播放器，只能把「这一次点击」带参拉起 App；
   * 但若 App 本来就在跑，卡片会直接发公共事件走 LiveActivity/LockScreenSession，
   * 只有 App 没起来、由卡片拉起冷启动时才走到这里。
   */
  notifyCardCommand(command: string): void {
    hilog.info(DOMAIN, TAG, 'card command %{public}s', command);
    this.dispatcher.emit('EchoPlayer', 'mediaCommand', JSON.stringify({ command: command }));
  }

  /**
   * 窗口尺寸 / 安全区变化（含横竖屏切换）→ 推最新 insets 给 Web。
   * 前端 EchoSystem.addListener('insetsChange') 收到后重算 --safe-* 变量。
   */
  notifyInsetsChange(): void {
    this.dispatcher.refreshInsets();
  }
}
