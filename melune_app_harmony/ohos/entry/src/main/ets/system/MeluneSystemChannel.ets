import { MethodCall, MethodChannel, EventChannel, EventSink, StreamHandler, FlutterEngine } from '@ohos/flutter_ohos';
import { MethodResult } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import { MethodCallHandler } from '@ohos/flutter_ohos/src/main/ets/plugin/common/MethodChannel';
import { common, bundleManager } from '@kit.AbilityKit';
import { picker, fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { request, deviceInfo } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { vibrator } from '@kit.SensorServiceKit';
import { sensor } from '@kit.SensorServiceKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BootProbe } from '../boot/BootProbe';

const TAG: string = 'MeluneSystem';
const SYSTEM_CHANNEL: string = 'com.xhd2005.puretone.v3/system';
const DOWNLOAD_CHANNEL: string = 'com.xhd2005.puretone.v3/downloads';
const SENSOR_CHANNEL: string = 'com.xhd2005.puretone.v3/sensors';

const AUDIO_EXT: string[] = ['mp3', 'flac', 'm4a', 'aac', 'wav', 'ogg', 'opus', 'ape', 'wma', 'dsf'];
const IMAGE_EXT: string[] = ['jpg', 'jpeg', 'png', 'webp', 'bmp'];

interface LocalTrack {
  id: string;
  title: string;
  artist: string;
  album: string;
  durationMs: number;
  duration: number;
  contentUri: string;
  relativePath: string;
  folder: string;
  format: string;
  coverUrl: string;
  size: number;
  /** 文件最后修改时间：没变就直接复用上次的解析结果，重启扫描不再逐个解标签 */
  mtimeMs: number;
}

interface DownloadState {
  id: string;
  task: request.DownloadTask;
  title: string;
  artist: string;
  album: string;
  ext: string;
  path: string;
  total: number;
  received: number;
}

/** 批量选文件后回给 Dart 的一份文本：名称 / 内容 / 读取错误。 */
interface PickedTextFile {
  name: string;
  text: string;
  error: string;
}

/**
 * Dart 侧 MeluneNativeSystem 的鸿蒙落地。
 *
 * 覆盖“能真正用起来”的那一半：本地文件夹导入（含内嵌封面/同名 .lrc）、
 * 下载到沙箱、文本/图片导出、扫码/网页登录等安卓独占能力一律回明确失败，
 * 让 Dart 走它自己的降级文案，而不是抛 MissingPluginException。
 */
export class MeluneSystemChannel {
  private engine: FlutterEngine;
  private ctx: common.UIAbilityContext;
  private methodChannel: MethodChannel | undefined = undefined;
  private downloadsChannel: EventChannel | undefined = undefined;
  private sensorChannel: EventChannel | undefined = undefined;
  private downloadSink: EventSink | undefined = undefined;
  private sensorSink: EventSink | undefined = undefined;
  private gravityOn: boolean = false;
  private downloads: Map<string, DownloadState> = new Map<string, DownloadState>();
  private scanning: boolean = false;
  /** 上一次成功扫描的结果（并发调用时直接回它，避免回空把界面清掉）。 */
  private cachedTracks: LocalTrack[] = [];

  constructor(engine: FlutterEngine, ctx: common.UIAbilityContext) {
    this.engine = engine;
    this.ctx = ctx;
  }

  register(): void {
    const messenger = this.engine.getDartExecutor().getBinaryMessenger();

    const handler: MethodCallHandler = {
      onMethodCall: (call: MethodCall, result: MethodResult) => {
        this.dispatch(call, result);
      }
    };
    this.methodChannel = new MethodChannel(messenger, SYSTEM_CHANNEL);
    this.methodChannel.setMethodCallHandler(handler);

    const downloadHandler: StreamHandler = {
      onListen: (args: ESObject, events: EventSink) => {
        this.downloadSink = events;
      },
      onCancel: (args: ESObject) => {
        this.downloadSink = undefined;
      }
    };
    this.downloadsChannel = new EventChannel(messenger, DOWNLOAD_CHANNEL);
    this.downloadsChannel.setStreamHandler(downloadHandler);

    const sensorHandler: StreamHandler = {
      onListen: (args: ESObject, events: EventSink) => {
        this.sensorSink = events;
        this.startGravity();
      },
      onCancel: (args: ESObject) => {
        this.sensorSink = undefined;
        this.stopGravity();
      }
    };
    this.sensorChannel = new EventChannel(messenger, SENSOR_CHANNEL);
    this.sensorChannel.setStreamHandler(sensorHandler);

    hilog.info(0x0D00, TAG, 'system channels registered');
  }

  /** 音频输出路由变化（车载蓝牙接入/断开）反向通知 Dart。 */
  notifyAudioRoute(isBluetooth: boolean, name: string): void {
    const channel = this.methodChannel;
    if (channel === undefined) {
      return;
    }
    const args: Map<string, Object> = new Map<string, Object>();
    args.set('isBluetooth', isBluetooth);
    args.set('name', name);
    try {
      channel.invokeMethod('audioRoute', args);
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(0x0D00, TAG, `notifyAudioRoute failed ${err.code} ${err.message}`);
    }
  }

  shutdown(): void {
    this.stopGravity();
    this.downloadSink = undefined;
    this.sensorSink = undefined;
  }

  // ---------------- gravity stream（舞台视差用，没人听就不耗电） ----------------

  private startGravity(): void {
    if (this.gravityOn) {
      return;
    }
    try {
      sensor.on(sensor.SensorId.GRAVITY, (data: sensor.GravityResponse) => {
        const sink = this.sensorSink;
        if (sink === undefined) {
          return;
        }
        const ev: Record<string, number> = {
          'gx': data.x,
          'gy': data.y,
          'gz': data.z
        };
        sink.success(ev);
      }, { interval: 100000000 });
      this.gravityOn = true;
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'gravity sensor unavailable');
    }
  }

  private stopGravity(): void {
    if (!this.gravityOn) {
      return;
    }
    try {
      sensor.off(sensor.SensorId.GRAVITY);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'gravity off failed');
    }
    this.gravityOn = false;
  }

  // ---------------- 参数读取 ----------------

  private strArg(call: MethodCall, key: string, fallback: string): string {
    const v: ESObject = call.argument(key);
    if (v === null || v === undefined) {
      return fallback;
    }
    return `${v}`;
  }

  private numArg(call: MethodCall, key: string, fallback: number): number {
    const v: ESObject = call.argument(key);
    if (typeof v === 'number') {
      return v as number;
    }
    return fallback;
  }

  private boolArg(call: MethodCall, key: string, fallback: boolean): boolean {
    const v: ESObject = call.argument(key);
    if (typeof v === 'boolean') {
      return v as boolean;
    }
    return fallback;
  }

  private stringListArg(call: MethodCall, key: string): string[] {
    const out: string[] = [];
    const raw: ESObject = call.argument(key);
    if (raw instanceof Array) {
      const arr = raw as Array<Object>;
      for (let i = 0; i < arr.length; i++) {
        const item = arr[i];
        if (item !== null && item !== undefined) {
          out.push(`${item}`);
        }
      }
    }
    return out;
  }

  private headerRecord(call: MethodCall): Record<string, string> {
    const out: Record<string, string> = {};
    const raw: ESObject = call.argument('headers');
    if (raw instanceof Map) {
      (raw as Map<Object, Object>).forEach((value: Object, key: Object) => {
        out[`${key}`] = `${value}`;
      });
    }
    return out;
  }

  // ---------------- 主分发 ----------------

  private dispatch(call: MethodCall, result: MethodResult): void {
    const method = call.method;
    hilog.info(0x0D00, TAG, `call ${method}`);
    switch (method) {
      case 'getDeviceInfo':
        this.getDeviceInfo(result);
        return;
      case 'bootProbe':
        result.success({
          'abilityMs': BootProbe.abilityMs,
          'windowStageMs': BootProbe.windowStageMs,
          'engineMs': BootProbe.engineMs,
          'indexMs': BootProbe.indexMs,
          'webLxMs': BootProbe.webLxMs,
          'webPluginMs': BootProbe.webPluginMs
        });
        return;
      case 'getAppDataDir':
        result.success(this.ctx.filesDir);
        return;
      case 'haptic':
        this.haptic(this.strArg(call, 'style', 'light'));
        result.success(null);
        return;
      case 'setScreenOrientation':
        this.setOrientation(this.strArg(call, 'mode', 'portrait'), result);
        return;
      case 'setKeepScreenOn':
        this.setKeepScreenOn(this.boolArg(call, 'enabled', true), result);
        return;
      case 'setImmersiveStatusBar':
        this.setImmersiveStatusBar(this.boolArg(call, 'hide', true), result);
        return;
      case 'pickLocalAudioFiles':
        this.pickFiles(result);
        return;
      case 'pickLocalAudioFolder':
        this.pickFolder(result);
        return;
      case 'scanLocalAudio':
        this.scanLocal(this.stringListArg(call, 'folderUris'), result);
        return;
      case 'readLocalAudioLyrics':
        this.readLyrics(this.strArg(call, 'uri', ''), result);
        return;
      case 'deleteLocalAudio':
        this.removeLocal(this.strArg(call, 'uri', ''), result);
        return;
      case 'probeUploadAudioFile':
        this.probeUpload(this.strArg(call, 'pathOrUri', ''), result);
        return;
      case 'readUploadFileSlice':
        this.readSlice(this.strArg(call, 'pathOrUri', ''), this.numArg(call, 'offset', 0),
          this.numArg(call, 'length', 0), result);
        return;
      case 'downloadAudioFile':
        this.downloadAudio(call, result);
        return;
      case 'fetchImageFile':
        this.fetchImageFile(call, result);
        return;
      case 'cancelAudioDownload':
        this.cancelDownload(this.strArg(call, 'taskId', ''), result);
        return;
      case 'exportTextFile':
        this.exportText(call, result);
        return;
      case 'pickFileText':
        this.pickFileText(call, result);
        return;
      case 'pickFileTextMulti':
        this.pickFileTextMulti(call, result);
        return;
      case 'shareImageFile':
        this.saveOrShareBase64(this.strArg(call, 'bytesBase64', ''),
          `MELUNE_${Date.now()}.png`, result, true);
        return;
      case 'saveBase64Image':
        this.saveOrShareBase64(this.strArg(call, 'base64Image', ''),
          this.strArg(call, 'fileName', 'MELUNE_QR.png'), result, false);
        return;
      case 'saveImageToGallery':
        this.saveRemoteImage(this.strArg(call, 'url', ''), this.strArg(call, 'title', 'MELUNE'), result);
        return;
      case 'shareText':
        this.shareText(this.strArg(call, 'text', ''), result);
        return;
      case 'openExternalUrl':
        this.openUrl(this.strArg(call, 'url', ''), result);
        return;
      case 'openFolder':
        result.success(false);
        return;
      case 'scanQrCode':
        result.success(this.failed('鸿蒙端暂不支持应用内扫码，请用手机相册扫码后粘贴链接'));
        return;
      case 'openWebLogin':
        result.success(this.failed('鸿蒙端暂不支持内嵌网页登录'));
        return;
      case 'downloadAndInstallApk':
        result.success({
          'ok': false,
          'needsInstallPermission': false,
          'message': '',
          'error': '鸿蒙端不走 APK 安装链路'
        });
        return;
      case 'checkOverlayPermission':
      case 'openOverlayPermissionSettings':
        result.success(false);
        return;
      case 'getDesktopLyricsConfig':
        result.success(this.desktopLyricsOff());
        return;
      case 'setDesktopLyricsConfig':
        result.success({
          'enabled': false,
          'locked': false,
          'hasPermission': false
        });
        return;
      case 'previewDesktopLyrics':
      case 'unlockDesktopLyrics':
        result.success(false);
        return;
      case 'checkNotificationPermission':
      case 'requestNotificationPermission':
        result.success(true);
        return;
      case 'openNotificationSettings':
      case 'openBatteryOptimizationSettings':
      case 'openOemBackgroundSettings':
        result.success(null);
        return;
      case 'isIgnoringBatteryOptimizations':
        result.success(true);
        return;
      case 'hasAudioPermission':
      case 'requestAudioPermission':
        result.success(true);
        return;
      case 'startAudioMatchCapture':
        result.success({
          'granted': false,
          'started': false,
          'error': '鸿蒙端暂不支持听歌识曲'
        });
        return;
      case 'getAudioMatchSnapshot':
        result.success({
          'pcmBase64': '',
          'durationMs': 0,
          'level': 0.0,
          'active': false
        });
        return;
      case 'stopAudioMatchCapture':
        result.success(null);
        return;
      case 'launchWeChatScanWithQr':
      case 'shareQrToWeChat':
        result.success({
          'launched': false,
          'message': '鸿蒙端无微信 SDK 接入'
        });
        return;
      default:
        if (method.startsWith('lanHost') || method.startsWith('lanDiscover')) {
          result.success('');
          return;
        }
        hilog.info(0x0D00, TAG, `unhandled ${method}`);
        result.notImplemented();
        return;
    }
  }

  private failed(message: string): Record<string, Object> {
    const m: Record<string, Object> = {
      'ok': false,
      'cancelled': true,
      'error': message
    };
    return m;
  }

  private desktopLyricsOff(): Record<string, Object> {
    const m: Record<string, Object> = {
      'enabled': false,
      'locked': false,
      'dualLine': true,
      'fontSize': 'medium',
      'colorPreset': 'dynamic',
      'style': 'glass',
      'hasPermission': false
    };
    return m;
  }

  // ---------------- 设备信息 / 触感 / 屏幕 ----------------

  private getDeviceInfo(result: MethodResult): void {
    let versionName = '3.0.0';
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      versionName = info.versionName;
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'bundle info failed');
    }
    const out: Record<string, Object> = {
      'brand': 'HarmonyOS',
      'model': deviceInfo.marketName,
      'device': deviceInfo.productModel,
      'osVersion': `${deviceInfo.osFullName} (API ${deviceInfo.sdkApiVersion})`,
      'versionName': versionName,
      'packageName': 'com.melune.player'
    };
    result.success(out);
  }

  private haptic(style: string): void {
    let duration = 30;
    if (style === 'heavy') {
      duration = 60;
    } else if (style === 'medium') {
      duration = 45;
    }
    try {
      vibrator.startVibration({ 'type': 'time', 'duration': duration }, { 'id': 0, 'usage': 'touch' });
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'vibrate failed');
    }
  }

  private async hostWindow(): Promise<window.Window | undefined> {
    try {
      const win = await window.getLastWindow(this.ctx);
      return win;
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'getLastWindow failed');
      return undefined;
    }
  }

  private setOrientation(mode: string, result: MethodResult): void {
    this.hostWindow().then((win: window.Window | undefined) => {
      if (win === undefined) {
        result.success(false);
        return;
      }
      let orientation: window.Orientation = window.Orientation.PORTRAIT;
      if (mode === 'landscape') {
        orientation = window.Orientation.LANDSCAPE;
      } else if (mode === 'auto' || mode === 'system' || mode === 'unspecified') {
        orientation = window.Orientation.AUTO_ROTATION;
      }
      win.setPreferredOrientation(orientation).then(() => {
        result.success(true);
      }).catch((e: BusinessError) => {
        hilog.warn(0x0D00, TAG, `orientation failed ${e.code}`);
        result.success(false);
      });
    });
  }

  /**
   * 歌词舞台全屏时隐藏系统状态栏。
   * 只切系统栏显隐，不动 setWindowLayoutFullScreen：
   * Flutter 的 XComponent 本来就铺满整窗（状态栏区域一直是应用自绘），
   * 之前顺手切了全屏布局，退出时恢复成非全屏会留出一条白色窗口底色。
   */
  private setImmersiveStatusBar(hide: boolean, result: MethodResult): void {
    this.hostWindow().then((win: window.Window | undefined) => {
      if (win === undefined) {
        result.success(false);
        return;
      }
      const bars: Array<'status' | 'navigation'> = hide ? [] : ['status', 'navigation'];
      win.setWindowSystemBarEnable(bars)
        .then(() => {
          result.success(true);
        })
        .catch((e: BusinessError) => {
          hilog.warn(0x0D00, TAG, `immersiveStatusBar failed ${e.code}`);
          result.success(false);
        });
    });
  }

  private setKeepScreenOn(enabled: boolean, result: MethodResult): void {
    this.hostWindow().then((win: window.Window | undefined) => {
      if (win === undefined) {
        result.success(false);
        return;
      }
      win.setWindowKeepScreenOn(enabled).then(() => {
        result.success(true);
      }).catch((e: BusinessError) => {
        hilog.warn(0x0D00, TAG, `keepScreenOn failed ${e.code}`);
        result.success(false);
      });
    });
  }

  // ---------------- 本地音乐：选择 / 扫描 / 歌词 ----------------

  private pickFiles(result: MethodResult): void {
    const opts: picker.DocumentSelectOptions = {
      maxSelectNumber: 500,
      fileSuffixFilters: ['音频|.mp3,.flac,.m4a,.aac,.wav,.ogg,.opus,.ape,.wma,.dsf']
    };
    const p = new picker.DocumentViewPicker(this.ctx);
    p.select(opts).then((uris: string[]) => {
      const paths: string[] = [];
      for (let i = 0; i < uris.length; i++) {
        paths.push(uris[i]);
      }
      const out: Record<string, Object> = {
        'paths': paths,
        'cancelled': paths.length === 0
      };
      result.success(out);
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `pick files failed ${e.code}`);
      result.success({ 'paths': [], 'cancelled': true });
    });
  }

  private pickFolder(result: MethodResult): void {
    const opts: picker.DocumentSelectOptions = {
      selectMode: picker.DocumentSelectMode.FOLDER,
      maxSelectNumber: 500
    };
    const p = new picker.DocumentViewPicker(this.ctx);
    p.select(opts).then((uris: string[]) => {
      if (uris.length === 0) {
        result.success({ 'cancelled': true, 'treeUri': '', 'label': '' });
        return;
      }
      const uri = uris[0];
      let path = uri;
      try {
        path = new fileUri.FileUri(uri).path;
      } catch (e) {
        hilog.warn(0x0D00, TAG, 'uri to path failed');
      }
      // 手机形态的系统文件选择器很多机型不支持"选文件夹"，会退化成选文件；
      // 这时把选中的音频复制进应用沙箱再扫，权限与整夹导入都不受影响。
      let isDir = false;
      try {
        isDir = fs.statSync(path).isDirectory();
      } catch (e) {
        isDir = false;
      }
      if (isDir) {
        const segs = path.split('/');
        const label = segs.length > 0 ? segs[segs.length - 1] : path;
        // 整夹导入同样要把音频复制进沙箱：外部目录的 uri 授权不保证重启后仍可读，
        // 只记住路径会出现"导入完关闭软件再进来，歌曲全没了"。
        this.importDir(path, label).then((dir: string) => {
          const target = dir.length > 0 ? dir : path;
          if (dir.length > 0) {
            this.saveLocalRoots([`file://${dir}`]);
          }
          const out: Record<string, Object> = {
            'cancelled': false,
            'treeUri': `file://${target}`,
            'label': label,
            'path': target
          };
          result.success(out);
        }).catch(() => {
          result.success({ 'cancelled': true, 'treeUri': '', 'label': '' });
        });
        return;
      }
      this.importPicked(uris).then((dir: string) => {
        if (dir.length > 0) {
          this.saveLocalRoots([`file://${dir}`]);
        }
        const out: Record<string, Object> = {
          'cancelled': dir.length === 0,
          'treeUri': dir.length > 0 ? `file://${dir}` : '',
          'label': '本地导入',
          'path': dir
        };
        result.success(out);
      }).catch(() => {
        result.success({ 'cancelled': true, 'treeUri': '', 'label': '' });
      });
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `pick folder failed ${e.code}`);
      result.success({ 'cancelled': true, 'treeUri': '', 'label': '' });
    });
  }

  /**
   * 把整夹音频复制进沙箱（filesDir/Music/Import/<目录名>），返回沙箱目录。
   * 同名同大小的已存在文件跳过，重复导入不会重复拷贝。
   */
  private async importDir(srcDir: string, label: string): Promise<string> {
    const dir = `${this.ctx.filesDir}/Music/Import/${this.safeName(label)}`;
    if (!this.ensureDir(dir)) {
      hilog.warn(0x0D00, TAG, 'mkdir import dir failed');
      return '';
    }
    const files: string[] = [];
    try {
      this.collect(srcDir, files, 0);
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'collect import dir failed');
    }
    let copied = 0;
    let kept = 0;
    for (let i = 0; i < files.length; i++) {
      const src = files[i];
      const name = this.safeName(src.substring(src.lastIndexOf('/') + 1));
      const dst = `${dir}/${name}`;
      try {
        const srcSize = fs.statSync(src).size;
        let dstSize = -1;
        try {
          dstSize = fs.accessSync(dst) ? fs.statSync(dst).size : -1;
        } catch (e) {
          dstSize = -1;
        }
        if (dstSize === srcSize && dstSize > 0) {
          kept++;
          continue;
        }
        fs.copyFileSync(src, dst);
        copied++;
      } catch (e) {
        hilog.warn(0x0D00, TAG, `copy ${name} failed`);
      }
    }
    hilog.info(0x0D00, TAG, `import dir copied=${copied} kept=${kept} total=${files.length}`);
    return copied + kept > 0 ? dir : '';
  }

  /** 把用户选中的音频复制进沙箱（filesDir/Music/Import），返回目录路径。 */
  private async importPicked(uris: string[]): Promise<string> {
    const dir = `${this.ctx.filesDir}/Music/Import`;
    if (!this.ensureDir(dir)) {
      hilog.warn(0x0D00, TAG, 'mkdir import failed');
      return '';
    }
    let copied = 0;
    for (let i = 0; i < uris.length; i++) {
      const src = this.toPath(uris[i]);
      if (!MeluneSystemChannel.audioFile(src)) {
        continue;
      }
      const name = this.safeName(src.substring(src.lastIndexOf('/') + 1));
      const dst = `${dir}/${name}`;
      try {
        fs.copyFileSync(src, dst);
        copied++;
      } catch (e) {
        hilog.warn(0x0D00, TAG, `copy ${name} failed`);
      }
    }
    hilog.info(0x0D00, TAG, `import copied=${copied} of ${uris.length}`);
    return copied > 0 ? dir : '';
  }

  private toPath(uriOrPath: string): string {
    if (uriOrPath.startsWith('file://')) {
      try {
        return new fileUri.FileUri(uriOrPath).path;
      } catch (e) {
        return uriOrPath;
      }
    }
    return uriOrPath;
  }

  private static audioFile(name: string): boolean {
    const dot = name.lastIndexOf('.');
    if (dot < 0) {
      return false;
    }
    const ext = name.substring(dot + 1).toLowerCase();
    return AUDIO_EXT.indexOf(ext) >= 0;
  }

  private static extOf(name: string): string {
    const dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  private collect(dir: string, out: string[], depth: number): void {
    if (depth > 8) {
      return;
    }
    let names: string[] = [];
    try {
      names = fs.listFileSync(dir);
    } catch (e) {
      hilog.warn(0x0D00, TAG, `list ${dir} failed`);
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      if (name.startsWith('.')) {
        continue;
      }
      const full = `${dir}/${name}`;
      let st: fs.Stat | undefined = undefined;
      try {
        st = fs.statSync(full);
      } catch (e) {
        continue;
      }
      if (st.isDirectory()) {
        this.collect(full, out, depth + 1);
      } else if (MeluneSystemChannel.audioFile(name)) {
        out.push(full);
      }
    }
  }

  /** 路径 -> 稳定短哈希（中文文件名全被滤成下划线会撞名，必须用哈希做封面文件名）。 */
  private static hashOf(raw: string): string {
    let h1 = 0x811c9dc5;
    for (let i = 0; i < raw.length; i++) {
      h1 = h1 ^ raw.charCodeAt(i);
      h1 = (h1 * 0x01000193) & 0xffffffff;
    }
    const hex = (h1 >>> 0).toString(16);
    return `c${hex}_${raw.length}`;
  }

  private writeCover(dir: string, sourceKey: string, data: ArrayBuffer): string {
    if (!this.ensureDir(dir)) {
      return '';
    }
    const coverPath = `${dir}/${MeluneSystemChannel.hashOf(sourceKey)}.jpg`;
    try {
      const f = fs.openSync(coverPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, data);
      fs.closeSync(f);
      return `file://${coverPath}`;
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'write cover failed');
      return '';
    }
  }

  /** 同目录兜底封面：同名图 → cover/folder/front/AlbumArt → 目录里唯一一张图。 */
  private siblingCover(folder: string, stem: string, dir: string): string {
    const names: string[] = [
      `${stem}.jpg`, `${stem}.jpeg`, `${stem}.png`,
      'cover.jpg', 'Cover.jpg', 'folder.jpg', 'Folder.jpg',
      'front.jpg', 'AlbumArt.jpg', 'albumart.jpg', 'cover.png', 'folder.png'
    ];
    for (let i = 0; i < names.length; i++) {
      const hit = this.copyCoverTo(`${folder}/${names[i]}`, dir);
      if (hit.length > 0) {
        return hit;
      }
    }
    // 名字对不上（封面叫「周深 - 歌名（Live）.jpg」、音频叫「周深 - 歌名.flac」这种）：
    // 把目录里的图列出来做一次模糊匹配，别再让整夹导入的歌全是灰底。
    let listing: string[] = [];
    try {
      listing = fs.listFileSync(folder);
    } catch (e) {
      return '';
    }
    const images: string[] = [];
    for (let i = 0; i < listing.length; i++) {
      const n = listing[i];
      if (n.startsWith('.')) {
        continue;
      }
      if (IMAGE_EXT.indexOf(MeluneSystemChannel.extOf(n)) >= 0) {
        images.push(n);
      }
    }
    if (images.length === 0) {
      return '';
    }
    const stemLow = stem.toLowerCase();
    for (let i = 0; i < images.length; i++) {
      const imageStem = images[i].substring(0, images[i].lastIndexOf('.')).toLowerCase();
      if (imageStem === stemLow) {
        const hit = this.copyCoverTo(`${folder}/${images[i]}`, dir);
        if (hit.length > 0) {
          return hit;
        }
      }
    }
    for (let i = 0; i < images.length; i++) {
      const imageStem = images[i].substring(0, images[i].lastIndexOf('.')).toLowerCase();
      if (imageStem.length >= 2 && (imageStem.indexOf(stemLow) >= 0 || stemLow.indexOf(imageStem) >= 0)) {
        const hit = this.copyCoverTo(`${folder}/${images[i]}`, dir);
        if (hit.length > 0) {
          return hit;
        }
      }
    }
    // 整个目录只有一张图：大概率就是这张专辑的封面
    if (images.length === 1) {
      return this.copyCoverTo(`${folder}/${images[0]}`, dir);
    }
    return '';
  }

  private copyCoverTo(candidate: string, dir: string): string {
    try {
      if (!fs.accessSync(candidate)) {
        return '';
      }
      if (!this.ensureDir(dir)) {
        return '';
      }
      const target = `${dir}/${MeluneSystemChannel.hashOf(candidate)}.jpg`;
      if (!fs.accessSync(target)) {
        fs.copyFileSync(candidate, target);
      }
      return `file://${target}`;
    } catch (e) {
      return '';
    }
  }
  /**
   * 解析单个音频文件。
   * 扫描慢的原因几乎全在这里：AVMetadataExtractor 每首都要开文件+解标签+解封面。
   * 所以先把「封面已经有缓存」的情况短路掉，封面图是最贵的一步。
   */
  private async readTrack(path: string, baseDir: string): Promise<LocalTrack | undefined> {
    const name = path.substring(path.lastIndexOf('/') + 1);
    let size = 0;
    let mtimeMs = 0;
    try {
      const st = fs.statSync(path);
      size = st.size;
      mtimeMs = st.mtime * 1000;
    } catch (e) {
      size = 0;
    }
    // 文件名当兜底元数据：CDN 下来的曲子 ID3 常常只有 "Track 2" 这种占位标题，
    // 这时用「歌手 - 歌名」的文件名拆出真实信息，别把 Track 2 当歌名。
    const stem = name.substring(0, Math.max(0, name.lastIndexOf('.')));
    let stemArtist = '';
    let stemTitle = stem;
    const dash = stem.indexOf(' - ');
    if (dash > 0) {
      stemArtist = stem.substring(0, dash).trim();
      stemTitle = stem.substring(dash + 3).trim();
    }
    let title = stemTitle.length > 0 ? stemTitle : stem;
    let artist = '';
    let album = '';
    let durationMs = 0;
    let coverUrl = '';
    const coverDir = `${baseDir}/Covers`;
    // 上次已经解出过封面就直接复用，不再 open 文件、不再 fetchAlbumCover
    let coverReady = false;
    const cachedCover = `${coverDir}/${MeluneSystemChannel.hashOf(path)}.jpg`;
    try {
      coverReady = fs.accessSync(cachedCover);
    } catch (e) {
      coverReady = false;
    }
    let fd = -1;
    try {
      fd = fs.openSync(path, fs.OpenMode.READ_ONLY).fd;
      const extractor = await media.createAVMetadataExtractor();
      extractor.fdSrc = { fd: fd };
      const meta = await extractor.fetchMetadata();
      if (meta.title !== undefined && meta.title.length > 0) {
        // "Track 2" / "track01" 这类占位标题不采信，继续用文件名里的真歌名
        const placeholder = /^(track|audio|untitled)\s*\d*$/i.test(meta.title.trim());
        if (!placeholder) {
          title = meta.title;
        }
      }
      if (meta.artist !== undefined && meta.artist.length > 0) {
        artist = meta.artist;
      }
      if (artist.length === 0 && stemArtist.length > 0) {
        artist = stemArtist;
      }
      if (meta.album !== undefined) {
        album = meta.album;
      }
      if (meta.duration !== undefined && meta.duration.length > 0) {
        const parsed = parseInt(meta.duration, 10);
        if (!isNaN(parsed)) {
          durationMs = parsed;
        }
      }
      if (coverReady) {
        coverUrl = `file://${cachedCover}`;
      } else {
        try {
          const pixel: image.PixelMap = await extractor.fetchAlbumCover();
          const packer = image.createImagePacker();
          const opts: image.PackingOption = { format: 'image/jpeg', quality: 82 };
          const buf = await packer.packing(pixel, opts);
          await packer.release();
          coverUrl = this.writeCover(coverDir, path, buf);
        } catch (e) {
          hilog.info(0x0D00, TAG, 'no embedded cover');
        }
      }
      await extractor.release();
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'metadata extract failed');
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e) {
        }
      }
    }
    const folder = path.substring(0, Math.max(0, path.lastIndexOf('/')));
    // 没有内嵌封面的（老 mp3 / 部分 wav）退到同目录外挂图：
    // 同名图、cover/folder/front/AlbumArt，最后退到「目录里只有一张图」。
    if (coverUrl.length === 0) {
      coverUrl = this.siblingCover(folder, stem, coverDir);
    }
    const track: LocalTrack = {
      id: path,
      title: title,
      artist: artist.length > 0 ? artist : '未知歌手',
      album: album.length > 0 ? album : folder.substring(folder.lastIndexOf('/') + 1),
      durationMs: durationMs,
      duration: Math.round(durationMs / 1000),
      contentUri: `file://${path}`,
      relativePath: name,
      folder: folder,
      format: MeluneSystemChannel.extOf(name),
      coverUrl: coverUrl,
      size: size,
      mtimeMs: mtimeMs
    };
    return track;
  }

  private async scanLocal(uris: string[], result: MethodResult): Promise<void> {
    if (this.scanning) {
      // 并发调用（冷启动 init + 本地页 initState 同时刷新）不能回空列表，
      // 否则 Dart 侧会用空结果把刚拉回来的本地歌覆盖掉，看起来就是"歌没了"。
      result.success({ 'permissionDenied': false, 'busy': true, 'tracks': this.cachedTracks });
      return;
    }
    this.scanning = true;
    const files: string[] = [];
    try {
      // uris 为空是"刷新本地库"的调用（启动/下拉刷新）：用上次选过的目录 + 沙箱音乐目录兜底，
      // 否则每次冷启动都扫 0 首、用户会以为封面/歌曲丢了。
      let roots: string[] = uris;
      if (roots.length === 0) {
        roots = this.loadLocalRoots();
      }
      const musicDir = `${this.ctx.filesDir}/Music`;
      roots.push(musicDir);
      for (let i = 0; i < roots.length; i++) {
        const path = this.toPath(roots[i]);
        let st: fs.Stat | undefined = undefined;
        try {
          st = fs.statSync(path);
        } catch (e) {
          hilog.warn(0x0D00, TAG, `stat ${path} failed`);
          continue;
        }
        if (st.isDirectory()) {
          this.collect(path, files, 0);
        } else if (MeluneSystemChannel.audioFile(path)) {
          files.push(path);
        }
      }
      const uniq: string[] = [];
      for (let i = 0; i < files.length; i++) {
        if (uniq.indexOf(files[i]) < 0) {
          uniq.push(files[i]);
        }
      }
      const baseDir = this.ctx.filesDir;
      // 上次的索引按路径建表：大小和 mtime 都没变的文件直接复用，
      // 不再 open AVFile、不再解标签解封面 —— 第二次以后的扫描基本就是走目录列表。
      const indexMap = new Map<string, LocalTrack>();
      const cachedList = this.loadLibraryIndex();
      for (let i = 0; i < cachedList.length; i++) {
        indexMap.set(cachedList[i].id, cachedList[i]);
      }
      const tracks: LocalTrack[] = [];
      const reuse: LocalTrack[] = [];
      const dirty: string[] = [];
      for (let i = 0; i < uniq.length; i++) {
        const path = uniq[i];
        let size = 0;
        let mtimeMs = 0;
        try {
          const st = fs.statSync(path);
          size = st.size;
          mtimeMs = st.mtime * 1000;
        } catch (e) {
          size = 0;
        }
        const old = indexMap.get(path);
        if (old !== undefined && old.size === size && old.mtimeMs === mtimeMs && size > 0) {
          reuse.push(old);
        } else {
          dirty.push(path);
        }
      }
      // 新文件并发解（4 路）：AVMetadataExtractor 是异步的，串行等待最浪费时间。
      const fresh: LocalTrack[] = [];
      const batchSize = 4;
      for (let i = 0; i < dirty.length; i += batchSize) {
        const batch = dirty.slice(i, i + batchSize);
        const parsed = await Promise.all(batch.map((p: string) => this.readTrack(p, baseDir)));
        for (let j = 0; j < parsed.length; j++) {
          const t = parsed[j];
          if (t !== undefined && t.durationMs >= 60000) {
            fresh.push(t);
          }
        }
      }
      for (let i = 0; i < reuse.length; i++) {
        if (reuse[i].durationMs >= 60000) {
          tracks.push(reuse[i]);
        }
      }
      for (let i = 0; i < fresh.length; i++) {
        tracks.push(fresh[i]);
      }
      hilog.info(0x0D00, TAG,
        `scan done roots=${roots.length} files=${uniq.length} reuse=${reuse.length} fresh=${fresh.length} tracks=${tracks.length}`);
      if (tracks.length > 0) {
        this.cachedTracks = tracks;
        this.saveLibraryIndex(tracks);
        const ok: Record<string, Object> = {
          'permissionDenied': false,
          'tracks': tracks
        };
        result.success(ok);
        return;
      }
      // 一个都没扫到：可能是外部目录的授权在重启后失效了，用索引兜底，
      // 索引里已经不存在的文件会在 loadLibraryIndex 里被丢掉。
      const cached = this.loadLibraryIndex();
      this.cachedTracks = cached;
      hilog.info(0x0D00, TAG, `scan empty, fallback index=${cached.length}`);
      const fallback: Record<string, Object> = {
        'permissionDenied': false,
        'tracks': cached
      };
      result.success(fallback);
    } catch (e) {
      hilog.error(0x0D00, TAG, 'scan failed');
      result.success({ 'permissionDenied': false, 'tracks': [] });
    } finally {
      this.scanning = false;
    }
  }

  private readLyrics(uri: string, result: MethodResult): void {
    const path = this.toPath(uri);
    const dot = path.lastIndexOf('.');
    const base = dot > 0 ? path.substring(0, dot) : path;
    const candidates: string[] = [`${base}.lrc`, `${base}.LRC`];
    for (let i = 0; i < candidates.length; i++) {
      try {
        if (fs.accessSync(candidates[i])) {
          const text = fs.readTextSync(candidates[i]);
          result.success(text);
          return;
        }
      } catch (e) {
        continue;
      }
    }
    result.success('');
  }

  /**
   * 删除本地曲目：音频文件 + 同名 .lrc + 缓存封面，并把条目从索引里摘掉。
   * 外部目录授权的文件删不掉时也照样摘索引，Dart 侧只会提示"已从资料库移除"。
   */
  private removeLocal(uri: string, result: MethodResult): void {
    const path = this.toPath(uri);
    if (path.length === 0) {
      result.success(false);
      return;
    }
    let fileRemoved = false;
    try {
      fs.unlinkSync(path);
      fileRemoved = true;
    } catch (e) {
      hilog.warn(0x0D00, TAG, `unlink ${path} failed`);
    }
    const dot = path.lastIndexOf('.');
    const base = dot > 0 ? path.substring(0, dot) : path;
    const extras: string[] = [`${base}.lrc`, `${base}.LRC`];
    // 自己沙箱里的音频会带一张同名封面（下载/导入时顺手落的），一起收掉；
    // 外部目录的同名图是用户的原始文件，不能动。
    if (path.startsWith(this.ctx.filesDir)) {
      extras.push(`${base}.jpg`, `${base}.png`);
    }
    for (let i = 0; i < extras.length; i++) {
      try {
        if (fs.accessSync(extras[i])) {
          fs.unlinkSync(extras[i]);
        }
      } catch (e) {
        continue;
      }
    }
    try {
      const cover = `${this.ctx.filesDir}/Covers/${MeluneSystemChannel.hashOf(path)}.jpg`;
      if (fs.accessSync(cover)) {
        fs.unlinkSync(cover);
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'drop cover failed');
    }
    // 索引里也摘掉，不然下次扫描/冷启动兜底又把这首带回来
    const kept: LocalTrack[] = [];
    const list = this.loadLibraryIndex();
    for (let i = 0; i < list.length; i++) {
      if (this.toPath(list[i].contentUri) !== path) {
        kept.push(list[i]);
      }
    }
    this.cachedTracks = kept;
    this.saveLibraryIndex(kept);
    hilog.info(0x0D00, TAG, `remove local ${path} file=${fileRemoved} kept=${kept.length}`);
    result.success(fileRemoved);
  }

  private probeUpload(pathOrUri: string, result: MethodResult): void {
    const path = this.toPath(pathOrUri);
    try {
      const st = fs.statSync(path);
      const out: Record<string, Object> = {
        'ok': true,
        'size': st.size,
        'name': path.substring(path.lastIndexOf('/') + 1),
        'path': path
      };
      result.success(out);
    } catch (e) {
      result.success({ 'ok': false, 'error': '读取音频信息失败' });
    }
  }

  private readSlice(pathOrUri: string, offset: number, length: number, result: MethodResult): void {
    const path = this.toPath(pathOrUri);
    let fd = -1;
    try {
      fd = fs.openSync(path, fs.OpenMode.READ_ONLY).fd;
      const buf = new ArrayBuffer(length);
      const read = fs.readSync(fd, buf, { offset: offset });
      const slice = buf.slice(0, read);
      const helper = new util.Base64Helper();
      const b64 = helper.encodeToStringSync(new Uint8Array(slice));
      result.success({ 'base64': b64, 'bytesRead': read });
    } catch (e) {
      result.success({ 'base64': '', 'bytesRead': 0 });
    } finally {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (e) {
        }
      }
    }
  }

  // ---------------- 下载 ----------------

  private emitDownload(ev: Record<string, Object>): void {
    const sink = this.downloadSink;
    if (sink !== undefined) {
      sink.success(ev);
    }
  }

  private safeName(raw: string): string {
    return raw.replace(/[\\/:*?"<>|]/g, '_');
  }

  /** 沙箱里 filesDir/Pictures/MELUNE 这种多级目录要逐级建，mkdirSync 不递归。 */
  private ensureDir(dir: string): boolean {
    try {
      if (fs.accessSync(dir)) {
        return true;
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'access dir failed');
    }
    const slash = dir.lastIndexOf('/');
    if (slash > 0) {
      this.ensureDir(dir.substring(0, slash));
    }
    try {
      fs.mkdirSync(dir);
    } catch (e) {
      hilog.warn(0x0D00, TAG, `mkdir ${dir} failed`);
    }
    try {
      return fs.accessSync(dir);
    } catch (e) {
      return false;
    }
  }

  /** 本 SDK 的 fs 没有 writeFileSync，统一走 openSync + writeSync。 */
  private writeTextFile(target: string, text: string): void {
    const f = fs.openSync(target, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(f.fd, text);
    } finally {
      fs.closeSync(f);
    }
  }

  /** 记住本地音乐目录（uri 或绝对路径），供"刷新本地库"时复用。 */
  private saveLocalRoots(roots: string[]): void {
    try {
      const target = `${this.ctx.filesDir}/local_roots.json`;
      this.writeTextFile(target, JSON.stringify(roots));
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'save local roots failed');
    }
  }

  /**
   * 本地库索引：把上次扫描结果落盘。
   * 外部目录（比如"下载/Music"）的 uri 授权不保证重启后还能读，
   * 只靠"重启再扫一遍"会出现"导入的音乐再进来全没了"，索引用来兜底。
   */
  private libraryIndexPath(): string {
    return `${this.ctx.filesDir}/local_library.json`;
  }

  private saveLibraryIndex(tracks: LocalTrack[]): void {
    try {
      this.writeTextFile(this.libraryIndexPath(), JSON.stringify(tracks));
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'save library index failed');
    }
  }

  /** 读索引，并丢掉文件已经不在的条目（用户删了文件就别再显示）。 */
  private loadLibraryIndex(): LocalTrack[] {
    const out: LocalTrack[] = [];
    try {
      const target = this.libraryIndexPath();
      if (!fs.accessSync(target)) {
        return out;
      }
      const arr = JSON.parse(fs.readTextSync(target)) as LocalTrack[];
      for (let i = 0; i < arr.length; i++) {
        const t = arr[i];
        if (t === null || t === undefined) {
          continue;
        }
        const p = this.toPath(t.contentUri);
        try {
          if (fs.accessSync(p)) {
            out.push(t);
          }
        } catch (e) {
          continue;
        }
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'load library index failed');
    }
    return out;
  }

  private loadLocalRoots(): string[] {
    const out: string[] = [];
    try {
      const target = `${this.ctx.filesDir}/local_roots.json`;
      if (!fs.accessSync(target)) {
        return out;
      }
      const text = fs.readTextSync(target);
      const arr = JSON.parse(text) as string[];
      for (let i = 0; i < arr.length; i++) {
        if (typeof arr[i] === 'string' && arr[i].length > 0) {
          out.push(arr[i]);
        }
      }
    } catch (e) {
      hilog.warn(0x0D00, TAG, 'load local roots failed');
    }
    return out;
  }

  /// 封面/头像这类图片走系统网络栈直下到指定文件。
  /// Flutter 侧 dart:io 的 TLS 栈在个别网络下连不上酷狗图片 CDN（证书链/解析），
  /// 这里用 request.downloadFile 兜底，成功后 Dart 侧直接读这个文件显示。
  private fetchImageFile(call: MethodCall, result: MethodResult): void {
    const url = this.strArg(call, 'url', '');
    const filePath = this.strArg(call, 'filePath', '');
    if (url.length === 0 || filePath.length === 0) {
      result.success({ 'ok': false, 'error': 'empty url or path' });
      return;
    }
    let finished = false;
    const finish = (payload: Record<string, Object>): void => {
      if (finished) {
        return;
      }
      finished = true;
      result.success(payload);
    };
    try {
      const cfg: request.DownloadConfig = {
        url: url,
        filePath: filePath,
        enableMetered: true,
        enableRoaming: true,
        title: 'cover',
        description: 'cover'
      };
      request.downloadFile(this.ctx, cfg).then((task: request.DownloadTask) => {
        task.on('complete', () => {
          finish({ 'ok': true, 'path': filePath });
        });
        task.on('fail', (err: number) => {
          finish({ 'ok': false, 'error': `fail ${err}` });
        });
      }).catch((e: BusinessError) => {
        finish({ 'ok': false, 'error': `${e.code} ${e.message}` });
      });
    } catch (e) {
      finish({ 'ok': false, 'error': `${e}` });
      return;
    }
    // 兜底超时，避免 Dart 侧永远等这个方法
    setTimeout(() => {
      finish({ 'ok': false, 'error': 'timeout' });
    }, 20000);
  }

  private downloadAudio(call: MethodCall, result: MethodResult): void {
    const taskId = this.strArg(call, 'taskId', `dl_${Date.now()}`);
    const url = this.strArg(call, 'url', '');
    if (url.length === 0) {
      result.success({ 'ok': false, 'error': '下载地址为空' });
      return;
    }
    const title = this.strArg(call, 'title', 'MELUNE');
    const artist = this.strArg(call, 'artist', '');
    const album = this.strArg(call, 'album', '');
    let ext = this.strArg(call, 'ext', 'mp3');
    if (ext.length === 0) {
      ext = 'mp3';
    }
    const headers = this.headerRecord(call);
    const dir = `${this.ctx.filesDir}/Music/MELUNE`;
    this.ensureDir(dir);
    const fileName = `${this.safeName(artist.length > 0 ? `${artist} - ${title}` : title)}.${ext}`;
    const filePath = `${dir}/${fileName}`;
    // 顺手存同名封面/歌词：CDN 下来的 mp3 一般没内嵌图，落一份 <同名>.jpg / .lrc，
    // 扫描时的 siblingCover() 与同名 .lrc 兜底就能把封面和歌词认出来。
    const stem = fileName.substring(0, Math.max(0, fileName.lastIndexOf('.')));
    const coverTarget = `${dir}/${stem}.jpg`;
    const lyrics = this.strArg(call, 'lyrics', '');
    const coverUrl = this.strArg(call, 'coverUrl', '');

    const config: request.DownloadConfig = {
      url: url,
      filePath: filePath,
      header: headers,
      enableMetered: true,
      enableRoaming: true,
      title: title,
      description: `下载 ${title}`
    };

    request.downloadFile(this.ctx, config).then((task: request.DownloadTask) => {
      const state: DownloadState = {
        id: taskId,
        task: task,
        title: title,
        artist: artist,
        album: album,
        ext: ext,
        path: filePath,
        total: 0,
        received: 0
      };
      this.downloads.set(taskId, state);

      task.on('progress', (received: number, total: number) => {
        state.received = received;
        state.total = total;
        const progress = total > 0 ? received / total : 0;
        const ev: Record<string, Object> = {
          'kind': 'audio',
          'taskId': taskId,
          'stage': 'downloading',
          'title': title,
          'artist': artist,
          'album': album,
          'ext': ext,
          'path': filePath,
          'progress': progress,
          'receivedSize': received,
          'totalSize': total,
          'done': false
        };
        this.emitDownload(ev);
      });

      task.on('complete', () => {
        if (lyrics.length > 0) {
          try {
            this.writeTextFile(`${dir}/${stem}.lrc`, lyrics);
          } catch (e) {
            hilog.warn(0x0D00, TAG, 'write lrc failed');
          }
        }
        if (coverUrl.startsWith('http')) {
          const coverCfg: request.DownloadConfig = {
            url: coverUrl,
            filePath: coverTarget,
            enableMetered: true,
            enableRoaming: true,
            title: `${title} cover`
          };
          request.downloadFile(this.ctx, coverCfg).then((t: request.DownloadTask) => {
            t.on('complete', () => {
              hilog.info(0x0D00, TAG, `cover saved ${coverTarget}`);
            });
            t.on('fail', () => {
              hilog.warn(0x0D00, TAG, 'cover download failed');
            });
          }).catch(() => {
            hilog.warn(0x0D00, TAG, 'cover download start failed');
          });
        }
        const ev: Record<string, Object> = {
          'kind': 'audio',
          'taskId': taskId,
          'stage': 'done',
          'title': title,
          'artist': artist,
          'album': album,
          'ext': ext,
          'path': filePath,
          'progress': 1.0,
          'receivedSize': state.received,
          'totalSize': state.total,
          'done': true,
          'error': ''
        };
        this.emitDownload(ev);
        this.downloads.delete(taskId);
      });

      task.on('fail', (err: number) => {
        const ev: Record<string, Object> = {
          'kind': 'audio',
          'taskId': taskId,
          'stage': 'failed',
          'title': title,
          'artist': artist,
          'album': album,
          'ext': ext,
          'path': filePath,
          'progress': 0.0,
          'done': true,
          'error': `下载失败(${err})`
        };
        this.emitDownload(ev);
        this.downloads.delete(taskId);
      });

      const ok: Record<string, Object> = {
        'ok': true,
        'taskId': taskId,
        'path': filePath
      };
      result.success(ok);
    }).catch((e: BusinessError) => {
      hilog.error(0x0D00, TAG, `download start failed ${e.code}`);
      result.success({ 'ok': false, 'error': `下载启动失败(${e.code})` });
    });
  }

  private cancelDownload(taskId: string, result: MethodResult): void {
    const state = this.downloads.get(taskId);
    if (state === undefined) {
      result.success(false);
      return;
    }
    state.task.delete().then(() => {
      this.downloads.delete(taskId);
      result.success(true);
    }).catch(() => {
      result.success(false);
    });
  }

  // ---------------- 导出 / 分享 ----------------

  private async writeTextTo(target: string, text: string): Promise<void> {
    const f = fs.openSync(target, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(f.fd, text);
    } finally {
      fs.closeSync(f);
    }
  }

  /**
   * 一次选多个文本文件读进内存（音源脚本批量导入）。
   * 洛雪/安妮兼容脚本常常是一堆 .js 一起导入，单个选太磨人。
   * 返回 { cancelled, files:[{name,text,error}], error }。
   */
  private pickFileTextMulti(call: MethodCall, result: MethodResult): void {
    const extensions = this.stringListArg(call, 'extensions');
    const maxRaw: ESObject = call.argument('maxSelect');
    let maxSelect = 50;
    if (typeof maxRaw === 'number' && (maxRaw as number) > 0) {
      maxSelect = Math.min(Math.floor(maxRaw as number), 100);
    }
    let filter = '.js,.json,.txt,.melune';
    if (extensions.length > 0) {
      const parts: string[] = [];
      for (let i = 0; i < extensions.length; i++) {
        let ext = extensions[i];
        if (ext.startsWith('*')) {
          ext = ext.substring(1);
        }
        if (!ext.startsWith('.')) {
          ext = `.${ext}`;
        }
        parts.push(ext);
      }
      filter = parts.join(',');
    }
    const opts: picker.DocumentSelectOptions = {
      maxSelectNumber: maxSelect,
      fileSuffixFilters: [`文件(${filter})|${filter}`]
    };
    const p = new picker.DocumentViewPicker(this.ctx);
    p.select(opts).then((uris: string[]) => {
      if (uris.length === 0) {
        result.success({ 'cancelled': true, 'files': [], 'error': '' });
        return;
      }
      const files: PickedTextFile[] = [];
      for (let i = 0; i < uris.length; i++) {
        const path = this.toPath(uris[i]);
        const name = path.substring(path.lastIndexOf('/') + 1);
        try {
          const text = fs.readTextSync(path);
          files.push({ name: name, text: text, error: '' });
        } catch (e) {
          files.push({ name: name, text: '', error: '读取文件失败' });
        }
      }
      hilog.info(0x0D00, TAG, `pickFileTextMulti picked=${files.length}`);
      result.success({ 'cancelled': false, 'files': files, 'error': '' });
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `pickFileTextMulti failed ${e.code}`);
      result.success({ 'cancelled': true, 'files': [], 'error': '' });
    });
  }

  /** 选一个文本文件读进内存（插件包 .melune/.json/.js、备份 JSON 导入都走这里）。 */
  private pickFileText(call: MethodCall, result: MethodResult): void {
    const extensions = this.stringListArg(call, 'extensions');
    // 注意：fileSuffixFilters 要的是 ".json,.js" 这种点前缀，写成 "*.json" 会一个都匹配不到（列表全空）。
    let filter = '.melune,.json,.js,.txt';
    if (extensions.length > 0) {
      const parts: string[] = [];
      for (let i = 0; i < extensions.length; i++) {
        let ext = extensions[i];
        if (ext.startsWith('*')) {
          ext = ext.substring(1);
        }
        if (!ext.startsWith('.')) {
          ext = `.${ext}`;
        }
        parts.push(ext);
      }
      filter = parts.join(',');
    }
    const opts: picker.DocumentSelectOptions = {
      maxSelectNumber: 1,
      fileSuffixFilters: [`文件(${filter})|${filter}`]
    };
    const p = new picker.DocumentViewPicker(this.ctx);
    p.select(opts).then((uris: string[]) => {
      if (uris.length === 0) {
        result.success({ 'cancelled': true, 'name': '', 'text': '', 'error': '' });
        return;
      }
      const path = this.toPath(uris[0]);
      const name = path.substring(path.lastIndexOf('/') + 1);
      try {
        const text = fs.readTextSync(path);
        hilog.info(0x0D00, TAG, `pickFileText ${name} bytes=${text.length}`);
        result.success({ 'cancelled': false, 'name': name, 'text': text, 'error': '' });
      } catch (e) {
        hilog.error(0x0D00, TAG, 'read picked file failed');
        result.success({ 'cancelled': false, 'name': name, 'text': '', 'error': '读取文件失败' });
      }
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `pickFileText failed ${e.code}`);
      result.success({ 'cancelled': true, 'name': '', 'text': '', 'error': '' });
    });
  }

  private exportText(call: MethodCall, result: MethodResult): void {    const fileName = this.strArg(call, 'fileName', `MELUNE_${Date.now()}.json`);
    const text = this.strArg(call, 'text', '');
    const saveOpts: picker.DocumentSaveOptions = {
      newFileNames: [fileName]
    };
    const p = new picker.DocumentViewPicker(this.ctx);
    p.save(saveOpts).then((uris: string[]) => {
      if (uris.length === 0) {
        result.success({ 'ok': false, 'message': '已取消导出', 'path': '' });
        return;
      }
      const uri = uris[0];
      try {
        this.writeTextTo(uri, text).then(() => {
          result.success({ 'ok': true, 'message': '已导出', 'path': uri });
        }).catch(() => {
          result.success({ 'ok': false, 'message': '写入文件失败', 'path': '' });
        });
      } catch (e) {
        result.success({ 'ok': false, 'message': '写入文件失败', 'path': '' });
      }
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `export save failed ${e.code}`);
      result.success({ 'ok': false, 'message': '已取消导出', 'path': '' });
    });
  }

  private saveOrShareBase64(base64: string, fileName: string, result: MethodResult, pickerFlow: boolean): void {
    if (base64.length === 0) {
      result.success({ 'ok': false, 'error': '图片数据为空' });
      return;
    }
    let bytes: Uint8Array;
    try {
      const helper = new util.Base64Helper();
      bytes = helper.decodeSync(base64);
    } catch (e) {
      result.success({ 'ok': false, 'error': '图片数据异常' });
      return;
    }
    const cachePath = `${this.ctx.cacheDir}/${this.safeName(fileName)}`;
    try {
      const f = fs.openSync(cachePath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, bytes.buffer);
      fs.closeSync(f);
    } catch (e) {
      result.success({ 'ok': false, 'error': '写图片失败' });
      return;
    }
    if (!pickerFlow) {
      result.success({ 'ok': true, 'path': cachePath });
      return;
    }
    const saveOpts: picker.DocumentSaveOptions = { newFileNames: [this.safeName(fileName)] };
    const p = new picker.DocumentViewPicker(this.ctx);
    p.save(saveOpts).then((uris: string[]) => {
      if (uris.length === 0) {
        result.success({ 'ok': false, 'error': '已取消保存' });
        return;
      }
      try {
        fs.copyFileSync(cachePath, uris[0]);
        result.success({ 'ok': true, 'path': uris[0] });
      } catch (e) {
        result.success({ 'ok': false, 'error': '保存失败' });
      }
    }).catch(() => {
      result.success({ 'ok': false, 'error': '已取消保存' });
    });
  }

  private saveRemoteImage(url: string, title: string, result: MethodResult): void {
    if (url.length === 0) {
      result.success({ 'ok': false, 'error': '封面地址为空' });
      return;
    }
    const dir = `${this.ctx.filesDir}/Pictures/MELUNE`;
    if (!this.ensureDir(dir)) {
      result.success({ 'ok': false, 'error': '创建目录失败' });
      return;
    }
    const target = `${dir}/${this.safeName(title)}.jpg`;
    const config: request.DownloadConfig = {
      url: url,
      filePath: target,
      enableMetered: true,
      description: 'MELUNE 封面'
    };
    request.downloadFile(this.ctx, config).then((task: request.DownloadTask) => {
      task.on('complete', () => {
        result.success({ 'ok': true, 'path': target });
      });
      task.on('fail', () => {
        result.success({ 'ok': false, 'error': '封面下载失败' });
      });
    }).catch(() => {
      result.success({ 'ok': false, 'error': '封面下载失败' });
    });
  }

  private shareText(text: string, result: MethodResult): void {
    if (text.length === 0) {
      result.success({ 'ok': false });
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then(() => {
        result.success({ 'ok': true });
      }).catch(() => {
        result.success({ 'ok': false });
      });
    } catch (e) {
      result.success({ 'ok': false });
    }
  }

  private openUrl(url: string, result: MethodResult): void {
    if (url.length === 0) {
      result.success(false);
      return;
    }
    this.ctx.startAbility({
      action: 'ohos.want.action.viewData',
      uri: url
    }).then(() => {
      result.success(true);
    }).catch((e: BusinessError) => {
      hilog.warn(0x0D00, TAG, `open url failed ${e.code}`);
      result.success(false);
    });
  }
}

