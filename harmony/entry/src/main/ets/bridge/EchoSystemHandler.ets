import { common } from '@kit.AbilityKit';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { notificationManager } from '@kit.NotificationKit';
import { vibrator } from '@kit.SensorServiceKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError, pasteboard, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeEmitter, InsetsPayload, NotificationPermissionPayload } from './BridgeTypes';
import { KvStore } from './KvStore';
import { LanConnectService } from './LanConnectService';
import { LanHostServer } from './LanHostServer';
import { lockSession } from './LockScreenSession';
import { LocalAudioHandler } from './LocalAudioHandler';
import { AudioDownloader } from './AudioDownloader';

const DOMAIN: number = 0x0000;
const TAG: string = 'EchoSystem';

/**
 * EchoSystem 插件的鸿蒙实现。
 *
 * 覆盖的是"让放映层跑起来"必需的那一批方法：
 *   - 键值存储 kvGet/kvSet/kvDelete/kvKeys
 *   - 窗口与安全区 getInsets/setStatusBarStyle/setKeepScreenOn
 *   - 触感 haptic/setHapticsEnabled
 *   - 权限与生命周期 checkNotificationPermission/requestNotificationPermission/exitApp/moveToBackground
 *
 * 本地音乐扫描（pickLocalAudioFolder/pickLocalAudioFiles/scanLocalAudio/...）
 * 见 LocalAudioHandler：鸿蒙没有 MediaStore 全盘索引，只能扫用户用文件选择器授权过的目录。
 */
export class EchoSystemHandler {
  private kv: KvStore = new KvStore();
  private lan: LanConnectService = new LanConnectService();
  private lanHost: LanHostServer = new LanHostServer();
  private localAudio: LocalAudioHandler = new LocalAudioHandler();
  private downloader: AudioDownloader = new AudioDownloader();
  private context: common.UIAbilityContext | null = null;
  private emitter: BridgeEmitter | null = null;
  private hapticsEnabled: boolean = true;

  attach(context: common.UIAbilityContext): void {
    this.context = context;
    this.localAudio.attach(context);
    this.downloader.attach(context);
    this.kv.attach(context);
    this.purgeStaleLocalQueue();
    // 被控端主机把远端事件（遥控指令、推歌、连接/断开）转成 Web 的 connectHostEvent
    this.lanHost.setEmitter((type: string, data: Record<string, Object>) => {
      const emitter = this.emitter;
      if (emitter !== null) {
        emitter.emit('EchoSystem', 'connectHostEvent', JSON.stringify({ type: type, data: data }));
      }
    });
  }

  /**
   * 一次性清掉旧版本留下的本地音乐播放队列。
   * r76/r77 之前的扫描会把上一首的歌名/封面串到下一首（AVMetadataExtractor 复用导致），
   * 那批脏数据还被持久化进了 player.queue.v1，恢复播放时就出现"封面是 A、歌名是 B"。
   * 现在扫描已修好，这里把旧队列/最近播放清一次，让队列按新扫描结果重建。
   */
  private purgeStaleLocalQueue(): void {
    const FLAG: string = 'local.queue.purge.v2';
    this.kv.get(FLAG).then((hit: string | null) => {
      if (hit !== null && hit === '1') {
        return;
      }
      return this.kv.delete('player.queue.v1')
        .then(() => this.kv.delete('player.recent.v1'))
        .then(() => this.kv.set(FLAG, '1'))
        .then(() => {
          hilog.info(0x0000, 'Melune', 'purged stale local queue (pre-r78 metadata shift)');
        });
    }).catch((error: Error) => {
      hilog.warn(0x0000, 'Melune', 'purge stale queue failed: %{public}s', error.message);
    });
  }

  setEmitter(emitter: BridgeEmitter): void {
    this.emitter = emitter;
    this.downloader.setEmitter(emitter);
  }

  async handle(method: string, options: Record<string, Object>): Promise<string> {
    switch (method) {
      // ---- 键值存储 ----
      case 'kvGet':
        return await this.kvGet(options);
      case 'kvSet':
        return await this.kvSet(options);
      case 'kvDelete':
        return await this.kvDelete(options);
      case 'kvKeys':
        return await this.kvKeys(options);

      // ---- 窗口 / 安全区 ----
      case 'getInsets':
        return await this.getInsets();
      case 'setStatusBarStyle':
        return await this.setStatusBarStyle(options);
      case 'setStatusBarHidden':
        return await this.setStatusBarHidden(options);
      case 'setKeepScreenOn':
        return await this.setKeepScreenOn(options);
      case 'setScreenOrientation':
        return await this.setScreenOrientation(options);

      // ---- 系统外观（暗色模式跟随） ----
      case 'getSystemAppearance':
        return this.getSystemAppearance();

      // ---- 弥音接力：LAN 发现 / 局域网 HTTP / 网络类型 ----
      case 'startLanDiscovery':
        return await this.lan.startDiscovery();
      case 'stopLanDiscovery':
        return await this.lan.stopDiscovery();
      case 'getDiscoveredLanPeers':
        return this.lan.getDiscoveredPeers();
      case 'lanHttpRequest':
        return await this.lan.httpRequest(options);
      case 'getNetworkStatus':
        return this.lan.networkStatus();
      // 手机端可作为"被控端主机"：起 TCP 43828 + 广播 beacon，配对码才有意义
      case 'startLanHost':
        if (this.context === null) {
          return JSON.stringify({ running: false, port: 0, peers: [], connectedClients: [] });
        }
        return await this.lanHost.start(this.context);
      case 'stopLanHost':
        return await this.lanHost.stop();
      case 'getLanHostInfo':
        return this.lanHost.info();
      case 'setLanHostAccountSecret':
        return await this.lanHost.setAccountSecret(this.optStr(options, 'secret'));
      case 'setLanHostDeviceName':
        return await this.lanHost.setDeviceName(this.optStr(options, 'name'));
      case 'rotateLanHostPin':
        return this.lanHost.rotatePin();
      case 'disconnectLanHostClient':
        return this.lanHost.disconnectClient(this.optStr(options, 'deviceId'));
      case 'startLanQuickTransfer':
        return this.lanHost.info();
      case 'updateLanHostSnapshot': {
        const snapshot = options['snapshot'];
        this.lanHost.setSnapshot(snapshot === undefined ? '{}' : JSON.stringify(snapshot));
        return JSON.stringify({ ok: true });
      }
      case 'updateLanHostPluginsJson':
        return JSON.stringify({ ok: true });
      case 'syncLanHostLocalLibrary': {
        const tracks = options['tracks'];
        let count: number = 0;
        if (tracks !== undefined && tracks !== null) {
          try {
            const parsed = JSON.parse(JSON.stringify(tracks)) as Object;
            if (parsed instanceof Array) {
              count = (parsed as Object[]).length;
            }
          } catch (error) {
            count = 0;
          }
        }
        this.lanHost.setLibraryCount(count);
        return JSON.stringify({ ok: true, tracks: [] });
      }
      case 'onConnectHostEvent':
        return JSON.stringify({ ok: true });
      case 'scanQrCode':
        return await this.scanQrCode();

      // ---- 触感 ----
      case 'haptic':
        return await this.haptic(options);
      case 'setHapticsEnabled':
        this.hapticsEnabled = options['enabled'] as boolean;
        return JSON.stringify({ enabled: this.hapticsEnabled });

      // ---- 生命周期 ----
      case 'exitApp':
        return await this.exitApp();
      case 'moveToBackground':
        return await this.moveToBackground();
      case 'notifyFirstFrameReady':
        return JSON.stringify({ ok: true });
      case 'completeOrientationTransition':
        return JSON.stringify({ dismissed: true });

      // ---- 权限 ----
      case 'checkNotificationPermission':
        return await this.checkNotificationPermission();
      case 'requestNotificationPermission':
        return await this.requestNotificationPermission();
      case 'openAppNotificationSettings':
        return await this.openAppNotificationSettings();
      case 'isIgnoringBatteryOptimizations':
        // 鸿蒙没有 Android 那套"电池优化白名单"，等价的保活手段是长时任务：
        // 状态直接取长时任务是否已经成功跑起来过。
        return JSON.stringify({ ignored: lockSession.isKeepAliveReady() });
      case 'openBatteryOptimizationSettings':
        return JSON.stringify({ opened: await this.enableKeepAlive() });
      case 'openAppDetailsSettings':
        return JSON.stringify({ opened: await this.enableKeepAlive() });
      case 'openOemBackgroundSettings':
        return JSON.stringify({ opened: await this.enableKeepAlive(), target: 'continuousTask' });
      case 'checkLocalAudioPermission':
      case 'requestLocalAudioPermission':
        // TODO(第二阶段)：走 PhotoAccessHelper 申请受限读媒体授权
        return JSON.stringify({ granted: true });
      case 'checkLockScreenOverlayPermission':
        return JSON.stringify({ granted: false });
      case 'openLockScreenPermissionSettings':
        return JSON.stringify({ opened: false });

      // ---- 桌面歌词 / 缓存统计：鸿蒙侧暂未实现，返回空结构 ----
      case 'getSnapshotCacheStats':
        return JSON.stringify({ usedBytes: 0, playlistCount: 0 });
      case 'clearSnapshotCache':
        return JSON.stringify({ cleared: true });
      case 'getDesktopLyricsConfig':
      case 'setDesktopLyricsConfig':
      case 'unlockDesktopLyrics':
      case 'previewDesktopLyrics':
      case 'getLaunchFlags':
        return '{}';

      // ---- 本地扫描：走 DocumentViewPicker 授权目录 + fileIo 递归 + AVMetadataExtractor ----
      case 'pickLocalAudioFolder':
        return await this.localAudio.pickFolder();
      case 'pickLocalAudioFiles':
        return await this.localAudio.pickFiles();
      case 'scanUploadFolderPaths':
        return await this.localAudio.scanFolderPaths(options);
      case 'scanLocalAudio':
        return await this.localAudio.scan(options);
      case 'readLocalAudioLyrics':
        return await this.localAudio.readLyrics(options);

      // ---- 2.9.0-beta.2 新增接口：能落地的落地，安卓专属语义给安全默认值 ----
      case 'copyToClipboard':
        return await this.copyToClipboard(options);
      case 'openExternalUrl':
        return await this.openExternalUrl(options);
      case 'getDeviceRomInfo':
        return this.deviceRomInfo();
      case 'consumePendingPluginBundle':
      case 'openIslandNotificationSettings':
        return JSON.stringify({ opened: false, consumed: false });
      case 'isWeChatInstalled':
      case 'shareQrToWeChat':
      case 'launchWeChatScanWithQr':
      case 'launchKugouWithQr':
        return JSON.stringify({ installed: false, launched: false, savedToGallery: false, ok: false });
      case 'shareImage':
      case 'shareTextFile':
        return JSON.stringify({ shared: false, saved: false, ok: false });
      case 'saveImageToGallery':
        return await this.saveImageToGallery(options);
      case 'downloadAudioFile':
        // 真正落盘 + 字节数校验；0 字节判失败并删空文件（旧版这里是空壳，导致"已下载但 0 B"）
        return await this.downloader.start(options);
      case 'cancelAudioDownload':
        return this.downloader.cancel(options);
      case 'syncDownloadedToFolder':
        // 把沙箱里已经下好的歌补进系统可见目录（授权修好后老文件也能出现在「文件」里）
        return await this.downloader.syncToFolder();
      case 'downloadAndInstallApk':
      case 'cancelUpdateDownload':
        return JSON.stringify({ started: false, cancelled: false, downloading: false });
      case 'probeUploadAudioFile':
        return JSON.stringify({ ok: false, exists: false, size: 0, mimeType: '' });
      case 'readAudioFileSliceBase64':
        return JSON.stringify({ ok: false, dataBase64: '', base64: '', readBytes: 0 });
      case 'getAudioMatchSnapshot':
        return JSON.stringify({ active: false, level: 0, snapshotBase64: '' });
      case 'startAudioMatchCapture':
      case 'stopAudioMatchCapture':
      case 'setAudioMatchOrbVisible':
      case 'updateAudioMatchOrbState':
      case 'notifyAudioMatchResult':
        return JSON.stringify({ ok: false, active: false });

      default:
        hilog.warn(DOMAIN, TAG, 'unhandled method: %{public}s', method);
        return '{}';
    }
  }

  /** EchoSystem.saveImageToGallery：真保存（沙箱 Pictures + 尽量镜像到系统可见目录） */
  private async saveImageToGallery(options: Record<string, Object>): Promise<string> {
    const rawImage: Object | undefined = options.base64Image;
    const base64Image: string = rawImage === undefined || rawImage === null
      ? String(options.base64 ?? '')
      : String(rawImage);
    const rawName: Object | undefined = options.fileName;
    const fileName: string = rawName === undefined || rawName === null ? '' : String(rawName);
    return await this.downloader.saveBase64Image(base64Image, fileName);
  }

  /** 剪贴板：系统 pasteboard，复制歌名/链接/歌词都能真落进系统剪贴板 */
  private async copyToClipboard(options: Record<string, Object>): Promise<string> {
    const text: string = String(options.text ?? '');
    if (text.length === 0) {
      return '{}';
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'copyToClipboard failed: %{public}s', err.message);
    }
    return '{}';
  }

  /** 外部链接：走 UIAbilityContext.openLink 交给系统浏览器 */
  private async openExternalUrl(options: Record<string, Object>): Promise<string> {
    const url: string = String(options.url ?? '').trim();
    if (url.length === 0) {
      return JSON.stringify({ opened: false });
    }
    try {
      await this.requireContext().openLink(url);
      return JSON.stringify({ opened: true });
    } catch (error) {
      const err = error as BusinessError;
      hilog.error(DOMAIN, TAG, 'openExternalUrl failed: %{public}s', err.message);
      return JSON.stringify({ opened: false });
    }
  }

  /** 设备信息：设置页「设备」区块用，别让它显示成 Android 空壳 */
  private deviceRomInfo(): string {
    let osName: string = 'HarmonyOS';
    let model: string = '';
    let sdkInt: number = 0;
    try {
      osName = deviceInfo.osFullName ?? 'HarmonyOS';
      model = deviceInfo.productModel ?? '';
      sdkInt = deviceInfo.sdkApiVersion ?? 0;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'deviceInfo unavailable: %{public}s', err.message);
    }
    return JSON.stringify({
      rom: 'aosp',
      romDisplayName: osName,
      manufacturer: 'HUAWEI',
      brand: 'HUAWEI',
      model: model,
      sdkInt: sdkInt,
    });
  }

  private requireContext(): common.UIAbilityContext {
    const ctx = this.context;
    if (ctx === null) {
      throw new Error('EchoSystem not attached');
    }
    return ctx;
  }

  private async mainWindow(): Promise<window.Window> {
    return await window.getLastWindow(this.requireContext());
  }

  private optStr(options: Record<string, Object>, key: string): string {
    const value = options[key];
    if (value === undefined || value === null) {
      return '';
    }
    return String(value);
  }

  private async kvGet(options: Record<string, Object>): Promise<string> {
    const key: string = options['key'] as string;
    const value: string | null = await this.kv.get(key);
    return JSON.stringify({ value: value });
  }

  private async kvSet(options: Record<string, Object>): Promise<string> {
    const key: string = options['key'] as string;
    const value: string = options['value'] as string;
    await this.kv.set(key, value);
    return JSON.stringify({ ok: true });
  }

  private async kvDelete(options: Record<string, Object>): Promise<string> {
    const key: string = options['key'] as string;
    await this.kv.delete(key);
    return JSON.stringify({ ok: true });
  }

  private async kvKeys(options: Record<string, Object>): Promise<string> {
    const prefix: string = options['prefix'] === undefined ? '' : options['prefix'] as string;
    const keys: string[] = await this.kv.keys(prefix);
    return JSON.stringify({ keys: keys });
  }

  private async getInsets(): Promise<string> {
    return JSON.stringify(await this.insetsPayload());
  }

  private async insetsPayload(): Promise<InsetsPayload> {
    const win: window.Window = await this.mainWindow();
    const systemArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
    const indicatorArea: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
    // 原版返回的是 CSS px，这里用 px2vp 换算成 vp（≈ CSS px）
    // 横屏时系统栏跑到左右两侧，left/right 不能永远是 0，否则横屏舞台会被刘海压住
    const left: number = Math.max(px2vp(systemArea.leftRect.width), px2vp(indicatorArea.leftRect.width));
    const right: number = Math.max(px2vp(systemArea.rightRect.width), px2vp(indicatorArea.rightRect.width));
    // 键盘弹起时系统的底层避让区会把「键盘」也算进来，bottomRect 会瞬间变成键盘高度（约 250~300vp）。
    // 之前外层直接拿它当 --safe-bottom：键盘一收起这个值留在原地，底部导航 / 迷你播放器
    // 就被顶到屏幕中间（搜索页那张截图）。安全区底边最多就是手势条那点高度，这里硬钳住。
    const bottomRaw: number = px2vp(indicatorArea.bottomRect.height);
    const bottom: number = Math.max(0, Math.min(bottomRaw, 48));
    const topRaw: number = px2vp(systemArea.topRect.height);
    const top: number = Math.max(0, Math.min(topRaw, 64));
    const insets: InsetsPayload = {
      top: top,
      bottom: bottom,
      left: left,
      right: right
    };
    return insets;
  }

  /**
   * 把当前安全区推给 Web（对应前端 EchoSystem.addListener('insetsChange')）。
   * 旋转屏幕后系统栏会换边，不推这一下的话 --safe-left/right 还是竖屏时的 0。
   */
  async pushInsets(): Promise<void> {
    const emitter = this.emitter;
    if (emitter === null) {
      return;
    }
    try {
      const payload: string = JSON.stringify(await this.insetsPayload());
      emitter.emit('EchoSystem', 'insetsChange', payload);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'pushInsets failed: %{public}s', err.message);
    }
  }

  /**
   * 屏幕方向：播放页「横屏舞台」专用。
   *
   * 前端 echoSystem.setScreenOrientation 期望拿到 { rotated, transitionId }：
   * rotated=true 表示原生真的转过去了，前端据此等 window resize 再挂载舞台；
   * 返回 false 则退回 Web 侧的纯 CSS 旋转动效。
   *
   * 鸿蒙侧直接调 window.setPreferredOrientation，不再像 Android 那样改 Activity 的
   * requestedOrientation。切回竖屏必须显式给 PORTRAIT，否则会一直停在横屏。
   */
  private async setScreenOrientation(options: Record<string, Object>): Promise<string> {
    const mode: string = this.optStr(options, 'mode');
    try {
      const win: window.Window = await this.mainWindow();
      const target: window.Orientation = mode === 'landscape'
        ? window.Orientation.LANDSCAPE
        : window.Orientation.PORTRAIT;
      await win.setPreferredOrientation(target);
      hilog.info(DOMAIN, TAG, 'orientation -> %{public}s', mode);
      // 系统栏换边是异步的，转完先补两次 insets，别等 Web 自己撞
      setTimeout(() => {
        this.pushInsets();
      }, 260);
      setTimeout(() => {
        this.pushInsets();
      }, 760);
      return JSON.stringify({ rotated: true, transitionId: 0 });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'setPreferredOrientation failed: %{public}s', err.message);
      return JSON.stringify({ rotated: false, transitionId: 0 });
    }
  }

  private async setStatusBarStyle(options: Record<string, Object>): Promise<string> {
    const darkIcons: boolean = options['darkIcons'] !== undefined && options['darkIcons'] as boolean;
    const win: window.Window = await this.mainWindow();
    await win.setWindowSystemBarProperties({
      statusBarContentColor: darkIcons ? '#000000' : '#FFFFFF'
    });
    return JSON.stringify({ ok: true });
  }

  /**
   * 播放页沉浸：隐藏 / 还原系统状态栏（通知栏）。
   *
   * 内容本来就整屏铺满（EntryAbility 里 setWindowLayoutFullScreen），这里只是把
   * 顶部的通知栏图标一起收掉，退出播放页立刻用 ['status'] 还原；导航条保持隐藏不变。
   */
  private async setStatusBarHidden(options: Record<string, Object>): Promise<string> {
    const hidden: boolean = options['hidden'] !== undefined && options['hidden'] as boolean;
    const win: window.Window = await this.mainWindow();
    const bars: Array<'status' | 'navigation'> = [];
    if (!hidden) {
      bars.push('status');
    }
    try {
      win.setWindowSystemBarEnable(bars);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'setWindowSystemBarEnable failed: %{public}s %{public}s',
        String(err.code), err.message);
      return JSON.stringify({ hidden: false });
    }
    return JSON.stringify({ hidden: hidden });
  }

  private async setKeepScreenOn(options: Record<string, Object>): Promise<string> {
    const enabled: boolean = options['enabled'] !== undefined && options['enabled'] as boolean;
    const win: window.Window = await this.mainWindow();
    await win.setWindowKeepScreenOn(enabled);
    return JSON.stringify({ enabled: enabled });
  }

  /**
   * 系统当前是否深色模式。
   *
   * UIAbilityContext.config.colorMode 会随系统深浅色切换同步刷新，
   * 配合 EntryAbility.onConfigurationUpdate 主动推送 systemAppearanceChange，
   * 前端 appearance='system' 时即可实时跟随，不必重启应用。
   */
  private getSystemAppearance(): string {
    let isDark: boolean = false;
    const ctx = this.context;
    if (ctx !== null) {
      isDark = ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    return JSON.stringify({ isDark: isDark });
  }

  /** 扫码（弥音接力配对二维码）：调系统扫码 UI，支持相册选图 */
  private async scanQrCode(): Promise<string> {
    try {
      const ctx: common.UIAbilityContext = this.requireContext();
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(ctx, {
        scanTypes: [scanCore.ScanType.ALL],
        enableAlbum: true
      });
      const text: string = result.originalValue === undefined ? '' : result.originalValue;
      return JSON.stringify({ scanned: text.length > 0, text: text, content: text, cancelled: false });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'scanQrCode failed: %{public}s', err.message);
      return JSON.stringify({ scanned: false, text: '', cancelled: true, error: err.message });
    }
  }

  private async haptic(options: Record<string, Object>): Promise<string> {
    if (!this.hapticsEnabled) {
      return JSON.stringify({ ok: false });
    }
    const style: string = options['style'] === undefined ? 'light' : options['style'] as string;
    const duration: number = style === 'heavy' ? 30 : (style === 'medium' ? 20 : 10);
    try {
      await vibrator.startVibration({
        type: 'time',
        duration: duration
      }, {
        id: 0,
        usage: 'touch'
      });
      return JSON.stringify({ ok: true });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'haptic failed: %{public}s', err.message);
      return JSON.stringify({ ok: false });
    }
  }

  private async exitApp(): Promise<string> {
    this.requireContext().terminateSelf();
    return JSON.stringify({ ok: true });
  }

  private async moveToBackground(): Promise<string> {
    this.requireContext().moveAbilityToBackground();
    return JSON.stringify({ ok: true });
  }

  private notificationPayload(granted: boolean): string {
    const payload: NotificationPermissionPayload = {
      granted: granted,
      systemEnabled: granted,
      runtimeGranted: granted
    };
    return JSON.stringify(payload);
  }

  /** 同步读开关：不会像异步版那样在个别版本上不回调，设置页刷新先走这里 */
  private isNotificationEnabledNow(): boolean | null {
    try {
      return notificationManager.isNotificationEnabledSync();
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'isNotificationEnabledSync failed code=%{public}d %{public}s',
        err.code, err.message);
      return null;
    }
  }

  /**
   * isNotificationEnabled 在个别版本上会迟迟不回调，而设置页是 Promise.all 一起刷的，
   * 一个卡住整页数据都空着 —— 同步版拿不到时退化成异步版，并给 1.2s 上限。
   */
  private async isNotificationEnabledSafe(): Promise<boolean> {
    const sync: boolean | null = this.isNotificationEnabledNow();
    if (sync !== null) {
      return sync;
    }
    try {
      const probe: Promise<boolean> = notificationManager.isNotificationEnabled();
      const timeout: Promise<boolean> = new Promise<boolean>((resolve: (value: boolean) => void) => {
        setTimeout(() => {
          resolve(false);
        }, 1200);
      });
      return await Promise.race([probe, timeout]);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'isNotificationEnabled failed code=%{public}d %{public}s',
        err.code, err.message);
      return false;
    }
  }

  private async sleep(ms: number): Promise<void> {
    await new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  /** 等用户在系统弹窗 / 半模态设置页里操作完，期间轮询系统开关 */
  private async waitNotificationEnabled(totalMs: number): Promise<boolean> {
    const step: number = 200;
    let waited: number = 0;
    while (waited <= totalMs) {
      if (this.isNotificationEnabledNow() === true) {
        return true;
      }
      await this.sleep(step);
      waited += step;
    }
    return await this.isNotificationEnabledSafe();
  }

  private emitNotificationChanged(granted: boolean): void {
    const emitter = this.emitter;
    if (emitter !== null) {
      emitter.emit('EchoSystem', 'notificationPermissionChanged', JSON.stringify({ granted: granted }));
      hilog.info(DOMAIN, TAG, 'emit notificationPermissionChanged granted=%{public}s', granted);
    }
  }

  /**
   * 弹系统通知授权框。
   * 关键坑：requestEnableNotification 的 Promise 在用户不点时永远不 resolve（r17 踩过死锁），
   * 所以这里走回调版、绝不去 await 它，状态一律靠轮询 isNotificationEnabledSync。
   */
  private fireEnableNotificationDialog(): void {
    const ctx = this.requireContext();
    try {
      notificationManager.requestEnableNotification(ctx, (err: BusinessError) => {
        if (err) {
          hilog.warn(DOMAIN, TAG, 'requestEnableNotification cb code=%{public}d %{public}s',
            err.code, err.message);
        } else {
          hilog.info(DOMAIN, TAG, 'requestEnableNotification accepted by user');
        }
      });
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'requestEnableNotification throw code=%{public}d %{public}s',
        err.code, err.message);
    }
  }

  private async checkNotificationPermission(): Promise<string> {
    return this.notificationPayload(await this.isNotificationEnabledSafe());
  }

  /** 「通知 · 去开启」：没授权就弹系统授权框，最多等 9s 拿用户的选择 */
  private async requestNotificationPermission(): Promise<string> {
    if (await this.isNotificationEnabledSafe()) {
      return this.notificationPayload(true);
    }
    this.fireEnableNotificationDialog();
    const granted: boolean = await this.waitNotificationEnabled(9000);
    this.emitNotificationChanged(granted);
    return this.notificationPayload(granted);
  }

  /**
   * 「通知设置」：真正打开系统的应用通知设置页（API 26 的半模态窗口，盖在应用里，关掉会回传设置）。
   * 老版本没有 withResult 就退 openNotificationSettings；两个都不可用才退回授权弹窗。
   */
  private async openAppNotificationSettings(): Promise<string> {
    const ctx: common.UIAbilityContext = this.requireContext();
    const before: boolean = await this.isNotificationEnabledSafe();
    if (this.showNotificationSettingsSheet(ctx)) {
      hilog.info(DOMAIN, TAG, 'notification settings sheet shown, before=%{public}s', before);
      return JSON.stringify({ opened: true, granted: before });
    }
    this.fireEnableNotificationDialog();
    const now: boolean = await this.waitNotificationEnabled(6000);
    this.emitNotificationChanged(now);
    return JSON.stringify({ opened: now, granted: now });
  }

  private showNotificationSettingsSheet(ctx: common.UIAbilityContext): boolean {
    try {
      const pending: Promise<notificationManager.NotificationSetting> =
        notificationManager.openNotificationSettingsWithResult(ctx);
      pending.then((setting: notificationManager.NotificationSetting) => {
        // 系统开关的同步读最可信；拿不到才用半模态回传的值
        const probe: boolean | null = this.isNotificationEnabledNow();
        let enabled: boolean = probe === true;
        const reported = setting.notificationEnabled;
        if (probe === null && reported !== undefined) {
          enabled = reported;
        }
        hilog.info(DOMAIN, TAG, 'notification settings closed enabled=%{public}s', enabled);
        this.emitNotificationChanged(enabled);
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'openNotificationSettingsWithResult rejected code=%{public}d %{public}s',
          error.code, error.message);
        this.emitNotificationChanged(this.isNotificationEnabledNow() === true);
      });
      return true;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code === 1600018) {
        // 设置窗已经在显示中，当成已打开
        return true;
      }
      hilog.warn(DOMAIN, TAG, 'openNotificationSettingsWithResult unavailable code=%{public}d %{public}s',
        err.code, err.message);
    }
    try {
      const pending: Promise<void> = notificationManager.openNotificationSettings(ctx);
      pending.then(() => {
        hilog.info(DOMAIN, TAG, 'notification settings (legacy) closed');
        this.emitNotificationChanged(this.isNotificationEnabledNow() === true);
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'openNotificationSettings rejected code=%{public}d %{public}s',
          error.code, error.message);
      });
      return true;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (err.code === 1600018) {
        return true;
      }
      hilog.warn(DOMAIN, TAG, 'openNotificationSettings unavailable code=%{public}d %{public}s',
        err.code, err.message);
      return false;
    }
  }

  /** 「后台保活」按钮：真正去申请长时任务，成功了前端就显示「已放行」 */
  private async enableKeepAlive(): Promise<boolean> {
    const ok: boolean = await lockSession.ensureContinuousTask();
    hilog.info(DOMAIN, TAG, 'enableKeepAlive -> %{public}s', ok);
    return ok;
  }
}
