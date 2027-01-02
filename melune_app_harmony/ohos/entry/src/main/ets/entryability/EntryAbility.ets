
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { BootProbe } from '../boot/BootProbe';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { MelunePlayerChannel } from '../player/MelunePlayerChannel';
import { MeluneSystemChannel } from '../system/MeluneSystemChannel';
import { MeluneLxRuntime } from '../plugins/MeluneLxRuntime';
import { MelunePluginRuntime } from '../plugins/MelunePluginRuntime';
import { MeluneAudioRoute } from '../system/MeluneAudioRoute';
import { MeluneEngineRef } from '../engine/MeluneEngineRef';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Want } from '@kit.AbilityKit';
import { AbilityConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG: string = 'MeluneEntry';

export default class EntryAbility extends FlutterAbility {
  private playerChannel: MelunePlayerChannel | undefined = undefined;
  private systemChannel: MeluneSystemChannel | undefined = undefined;
  /** 卡片带参拉起时 want 里的动作，等引擎与通道就绪后再执行 */
  private pendingCardAction: string = '';
  private pendingOpenNowPlaying: boolean = false;
  /** 卡片冷启时要在 windowStage 建好后立刻最小化回桌面 */
  private windowStageRef: window.WindowStage | undefined = undefined;
  /**
   * 「这次拉起只为了放歌」的标记：不能复用 pendingCardAction —— configureFlutterEngine 里的
   * flushCardIntent 会先把它清空，等 onWindowStageCreate 时就读不到意图了（之前最小化一直没生效就是这个）。
   */
  private cardLaunchNeedsMinimize: boolean = false;
  /** 退到后台的时刻（ms）：用来判断「离开多久再回来要重建 Flutter 画面」 */
  private backgroundedAt: number = 0;

  onWindowStageCreate(windowStage: window.WindowStage): void {
    BootProbe.windowStageMs = Date.now();
    super.onWindowStageCreate(windowStage);
    this.windowStageRef = windowStage;
    if (this.cardLaunchNeedsMinimize) {
      this.minimizeForCard();
    }
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    BootProbe.engineMs = Date.now();
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    // 系统返回键 / 边缘返回手势要从页面层投递给 Dart 的 Navigator，先把引擎登记起来
    MeluneEngineRef.attach(flutterEngine);
    // 弥音自己的播放通道：Dart 侧 MeluneNativePlayer 走的就是 com.xhd2005.puretone.v3/player
    try {
      this.playerChannel = new MelunePlayerChannel(flutterEngine, this.context);
      this.playerChannel.register();
    } catch (e) {
      hilog.error(0x0D00, TAG, 'player channel register failed');
    }
    // 系统通道：本地导入 / 下载 / 导出 / 设备信息，对应 Dart 侧 MeluneNativeSystem
    try {
      this.systemChannel = new MeluneSystemChannel(flutterEngine, this.context);
      this.systemChannel.register();
    } catch (e) {
      hilog.error(0x0D00, TAG, 'system channel register failed');
    }
    // 洛雪/插件 .js 的 JS 沙箱通道：Dart 侧 Lx 引擎走 com.xhd2005.puretone.v3/lx_js
    try {
      MeluneLxRuntime.instance().register(flutterEngine);
    } catch (e) {
      hilog.error(0x0D00, TAG, 'lx runtime register failed');
    }
    // 第三方插件（melune-ext/v1）宿主：Dart 侧 MelunePluginHub 走 com.xhd2005.puretone.v3/plugin_js
    try {
      MelunePluginRuntime.instance().register(flutterEngine, this.context);
    } catch (e) {
      hilog.error(0x0D00, TAG, 'plugin runtime register failed');
    }
    // 音频输出路由：车载蓝牙接入/断开时通知 Dart 调整默认音量
    try {
      MeluneAudioRoute.instance().start((isBluetooth: boolean, name: string) => {
        const channel = this.systemChannel;
        if (channel !== undefined) {
          channel.notifyAudioRoute(isBluetooth, name);
        }
      });
    } catch (e) {
      hilog.error(0x0D00, TAG, 'audio route watcher failed');
    }
    this.flushCardIntent();
  }

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    BootProbe.abilityMs = Date.now();
    this.readCardIntent(want);
    super.onCreate(want, launchParam);
    // 卡片播控冷启：这次拉起只是为了放歌，播完就回到桌面，别把用户按在 App 里。
    // 真正的 minimize 放在 onWindowStageCreate（窗口有了才缩得下去）。
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.readCardIntent(want);
    super.onNewWant(want, launchParam);
    // 应用已经在跑：通道是现成的，直接执行
    this.flushCardIntent();
    // 从卡片点进来（App 在后台）也立刻退回桌面，只在后台放歌
    if (this.cardLaunchNeedsMinimize) {
      this.minimizeForCard();
    }
  }

  /** want 里识别卡片带过来的意图：melune_card_action（按钮） / melune_open（点卡片） */
  private readCardIntent(want: Want): void {
    const params: Record<string, Object> = want.parameters === undefined ? {} : want.parameters;
    const action: Object | undefined = params['melune_card_action'];
    if (action !== undefined && action !== null) {
      this.pendingCardAction = `${action}`;
      this.cardLaunchNeedsMinimize = true;
      hilog.info(0x0D00, TAG, 'card action intent %{public}s', this.pendingCardAction);
    }
    const open: Object | undefined = params['melune_open'];
    if (open !== undefined && open !== null && `${open}` === 'nowplaying') {
      this.pendingOpenNowPlaying = true;
      hilog.info(0x0D00, TAG, 'card open nowplaying intent');
    }
  }

  /**
   * 卡片播控冷启后立即把窗口最小化回桌面。
   * 卡片只能 router 拉起 UIAbility（会闪一下窗口），没有「不起界面直接后台播」的通道，
   * 所以这里做到最接近的一步：等窗口真正建好就 minimize，播放交给长时任务继续跑。
   */
  private minimizeForCard(): void {
    // 一次性用掉：否则下次普通启动（桌面图标/多任务）也会被这条记录再缩回桌面
    this.cardLaunchNeedsMinimize = false;
    let tries = 0;
    const attempt = (): void => {
      tries += 1;
      hilog.info(0x0D00, TAG, 'card minimize attempt %{public}d', tries);
      // 优先用 windowStage 的主窗口：onCreate 阶段 getLastWindow 可能一直 pending，永远等不到
      let win: window.Window | undefined = undefined;
      try {
        win = this.windowStageRef?.getMainWindowSync();
      } catch (e) {
        const err = e as BusinessError;
        hilog.warn(0x0D00, TAG, 'card window sync failed %{public}d', err.code);
        win = undefined;
      }
      if (win === undefined) {
        window.getLastWindow(this.context).then((w: window.Window) => {
          try {
            w.minimize().then(() => {
              hilog.info(0x0D00, TAG, 'card cold start -> window minimized, play in background');
            }).catch((e: BusinessError) => {
              hilog.warn(0x0D00, TAG, 'card minimize failed %{public}d', e.code);
            });
          } catch (e) {
            const err = e as BusinessError;
            hilog.warn(0x0D00, TAG, 'card minimize threw %{public}d', err.code);
          }
        }).catch((e: BusinessError) => {
          hilog.warn(0x0D00, TAG, 'card window not ready %{public}d try=%{public}d', e.code, tries);
          if (tries < 20) {
            setTimeout(attempt, 250);
          }
        });
        return;
      }
      try {
        win.minimize().then(() => {
          hilog.info(0x0D00, TAG, 'card cold start -> window minimized, play in background');
        }).catch((e: BusinessError) => {
          hilog.warn(0x0D00, TAG, 'card minimize failed %{public}d try=%{public}d', e.code, tries);
          if (tries < 20) {
            setTimeout(attempt, 250);
          }
        });
      } catch (e) {
        const err = e as BusinessError;
        hilog.warn(0x0D00, TAG, 'card minimize threw %{public}d try=%{public}d', err.code, tries);
        if (tries < 20) {
          setTimeout(attempt, 250);
        }
      }
    };
    // 窗口一建好就缩回桌面，别让用户对着「已经拉起的界面」干等；
    // 前几次间隔压到 120ms，失败再放宽到 250ms 重试。
    setTimeout(attempt, 0);
  }

  private flushCardIntent(): void {
    const channel = this.playerChannel;
    if (channel === undefined) {
      return;
    }
    const action: string = this.pendingCardAction;
    const open: boolean = this.pendingOpenNowPlaying;
    this.pendingCardAction = '';
    this.pendingOpenNowPlaying = false;
    if (action.length > 0) {
      channel.handleCardAction(action);
    }
    if (open) {
      channel.requestOpenNowPlaying();
    }
  }

  onBackground(): void {
    this.backgroundedAt = Date.now();
    super.onBackground();
  }

  /**
   * 回到前台：引擎在 Inactive -> Resumed 时会做一次 GpuReclaim，但旧的 XComponent surface
   * 已经失效、不会自动重建，于是回到 App 只有一整屏纯黑（Dart 控件树还在，但怎么点都没反应）。
   * 这里把承载 Flutter 的 XComponent 强制重建一次（换 if 分支重挂 FlutterPage），
   * 让引擎重新 nativeSetWindow 到新 surface 上。
   */
  onForeground(): void {
    super.onForeground();
    const away: number = this.backgroundedAt > 0 ? Date.now() - this.backgroundedAt : 0;
    this.backgroundedAt = 0;
    if (away < 1500) {
      return;
    }
    try {
      const storage = LocalStorage.getShared();
      storage.setOrCreate<number>('flutterSurfaceEpoch', Date.now());
      hilog.info(0x0D00, TAG, 'resume after %{public}d ms -> rebuild flutter surface', away);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(0x0D00, TAG, 'surface rebuild failed %{public}d', err.code);
    }
  }

  onDestroy(): void {
    MeluneEngineRef.detach();
    const channel = this.playerChannel;
    this.playerChannel = undefined;
    if (channel !== undefined) {
      channel.shutdown().catch(() => {
        hilog.warn(0x0D00, TAG, 'shutdown failed');
      });
    }
    const sys = this.systemChannel;
    this.systemChannel = undefined;
    if (sys !== undefined) {
      sys.shutdown();
    }
    super.onDestroy();
  }
}
