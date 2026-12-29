import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { CardPresence } from '../bridge/CardPresence';
import { LaunchIntent } from '../bridge/LaunchIntent';
import { LocalAudioHandler } from '../bridge/LocalAudioHandler';
import { CardSnapshot, formBridge } from '../bridge/FormBridge';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneAbility';
const PROBE_TAG: string = 'MeluneProbe';

export default class EntryAbility extends UIAbility {
  private heartbeatTimer: number = -1;
  /** 上次真正落盘心跳的时间：按「有无卡片 / 是否在播」动态定节拍，别白写闪存 */
  private lastHeartbeatAt: number = 0;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onCreate');
    this.handleLaunchWant(want);
    this.handleCardActionWant(want, true);
    this.handleProbeWant(want);
    this.startHeartbeat();
  }

  /**
   * 心跳：卡片进程靠它判断「App 是不是活着、能不能收公共事件」。
   *
   * 桌面卡片点按钮时，如果 App 进程在（含带长时任务的后台播放），
   * 卡片发公共事件、这里订阅方直接切歌，不打断当前界面；
   * 如果 App 根本没起来（或者已被冻结），公共事件没人收，表现为「点了没反应」，
   * 所以卡片那边超过窗口时间没看到心跳，就改成带参 startAbility 把 App 拉起来。
   *
   * 写盘间隔压到 2s：窗口越短，「刚被杀掉几百毫秒内点卡片」这种边界越不容易漏。
   */
  private startHeartbeat(): void {
    this.writeHeartbeatTick();
    if (this.heartbeatTimer !== -1) {
      return;
    }
    this.heartbeatTimer = setInterval(() => {
      this.writeHeartbeatTick();
    }, 2000);
  }

  /**
   * 心跳节拍：
   * - 一张卡片都没有 → 直接不写（没有任何读者，写了纯浪费电和闪存寿命）
   * - 播放中 → 2s（卡片上的进度、歌词要靠它刷新）
   * - 暂停 → 8s（只是「App 还活着」这一个信号，没必要 2s 一次；卡片判活窗口已同步放宽到 12s）
   */
  private writeHeartbeatTick(): void {
    if (!CardPresence.hasCards()) {
      return;
    }
    const now: number = Date.now();
    const gap: number = CardPresence.isPlaying() ? 2000 : 8000;
    if (now - this.lastHeartbeatAt < gap - 200) {
      return;
    }
    this.lastHeartbeatAt = now;
    this.writeHeartbeat();
  }

  private writeHeartbeat(): void {
    try {
      const path: string = `${this.context.filesDir}/melune_app_heartbeat`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, String(Date.now()));
      fs.closeSync(file);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'write heartbeat failed: %{public}s', err.message);
    }
  }

  private stopHeartbeat(): void {
    if (this.heartbeatTimer !== -1) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = -1;
    }
    // App 走了就别让卡片继续挂着「暂停」双竖条：把快照改成未播放，再推一次
    this.markCardStopped();
    try {
      const path: string = `${this.context.filesDir}/melune_app_heartbeat`;
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'clear heartbeat failed: %{public}s', err.message);
    }
  }

  /** 退出时把卡片快照的 playing 置 false 并回推（force-stop 走不到这里，卡片侧另有判活兜底） */
  private markCardStopped(): void {
    const statePath: string = `${this.context.filesDir}/melune_card_state.json`;
    try {
      if (!fs.accessSync(statePath)) {
        return;
      }
      const raw: string = fs.readTextSync(statePath);
      const parsed = JSON.parse(raw) as Record<string, Object>;
      parsed['playing'] = false;
      const file = fs.openSync(statePath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, JSON.stringify(parsed));
      fs.closeSync(file);
      const snapshot: CardSnapshot = {
        title: parsed['title'] === undefined ? '' : parsed['title'] as string,
        artist: parsed['artist'] === undefined ? '' : parsed['artist'] as string,
        lyric: parsed['lyric'] === undefined ? '' : parsed['lyric'] as string,
        cover: parsed['cover'] === undefined ? '' : parsed['cover'] as string,
        playing: false,
        positionMs: 0,
        durationMs: parsed['durationMs'] === undefined ? 0 : parsed['durationMs'] as number,
        seq: parsed['seq'] === undefined ? 0 : parsed['seq'] as number,
        favorite: parsed['favorite'] === true
      };
      formBridge.pushNow(snapshot);
      this.appendCardLog('app destroy -> card playing=false');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'markCardStopped failed: %{public}s', err.message);
    }
  }

  /** 诊断：卡片点击相关的每一步都按行追加，hdc cat 就能看到完整链路 */
  private appendCardLog(line: string): void {
    try {
      const path: string = `${this.context.filesDir}/melune_card_clicks.txt`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.APPEND);
      fs.writeSync(file.fd, `${Date.now()} ${line}\n`);
      fs.closeSync(file);
    } catch (error) {
      // 诊断失败不影响主流程
    }
  }

  /**
   * 桌面卡片按钮带参拉起：want.parameters.melune_card_action = playPause | next | prev
   *
   * 冷启动（onCreate）时 Web 还没起，播放器也没有「当前歌曲」，
   * 所以 playPause 一律按「播放」处理，而不是 toggle —— 否则可能刚恢复就又被暂停。
   * 热启动（onNewWant）时 App 本来就在跑，按 toggle 处理。
   */
  private handleCardActionWant(want: Want, cold: boolean): void {
    const keys: string = want.parameters === undefined ? 'none' : Object.keys(want.parameters).join(',');
    this.appendCardLog(`want cold=${cold} keys=${keys}`);
    const raw: string | undefined = want.parameters === undefined
      ? undefined : want.parameters['melune_card_action'] as string;
    if (raw === undefined || raw.length === 0) {
      return;
    }
    let command: string = '';
    if (raw === 'playPause') {
      command = cold ? 'play' : 'toggle';
    } else if (raw === 'next') {
      command = 'next';
    } else if (raw === 'prev') {
      command = 'previous';
    } else if (raw === 'favorite') {
      command = 'toggleFavorite';
    }
    if (command.length === 0) {
      return;
    }
    if (command === 'toggleFavorite') {
      // 卡片爱心：拉起 App 时顺手把播放页打开，否则用户看不到收藏反馈
      LaunchIntent.requestOpenNowPlaying();
    }
    hilog.info(DOMAIN, TAG, 'card action %{public}s -> %{public}s cold=%{public}s',
      raw, command, String(cold));
    this.appendCardLog(`launch want melune_card_action=${raw} -> ${command} cold=${cold}`);
    if (cold) {
      // 冷启动：Web 播放器还没起来，先存着，等前端挂上 mediaCommand 监听时补推
      LaunchIntent.requestCardCommand(command);
    }
    try {
      this.context.eventHub.emit('melune.cardCommand', command);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'emit cardCommand failed: %{public}s', err.message);
    }
  }

  /**
   * 本地音乐自检（诊断用，只在带参启动时跑）：
   *   hdc shell aa start -a EntryAbility -b com.melune.player --ps melune_probe scan
   * 走一遍「选目录 → 扫描 → 取第一首交给播放器」，把结果写进 hilog，
   * 用来在插件 UI 不透传的情况下确认原生链路是否真的通。
   */
  private handleProbeWant(want: Want): void {
    const mode: string | undefined = want.parameters === undefined
      ? undefined : want.parameters['melune_probe'] as string;
    if (mode === undefined || mode !== 'scan') {
      return;
    }
    setTimeout(() => {
      void this.runLocalAudioProbe();
    }, 2500);
  }

  private async runLocalAudioProbe(): Promise<void> {
    const handler = new LocalAudioHandler();
    handler.attach(this.context);
    const lines: string[] = [];
    const log = (text: string): void => {
      lines.push(text);
      hilog.error(DOMAIN, PROBE_TAG, '%{public}s', text);
    };
    log('probe start');
    try {
      const picked: string = await handler.pickFolder();
      log(`picked=${picked}`);
      const parsed = JSON.parse(picked) as Record<string, Object>;
      if (parsed['cancelled'] === true) {
        log('cancelled');
        this.writeProbe(lines);
        return;
      }
      const uri: string = parsed['treeUri'] as string;
      // 逐项试探：目录 URI 到底能被哪些 fs 接口吃下去
      log(`diag listFile(uri): ${await this.tryList(uri)}`);
      let path: string = '';
      try {
        path = new fileUri.FileUri(uri).path;
        log(`diag FileUri.path=${path}`);
      } catch (error) {
        log(`diag FileUri failed: ${JSON.stringify(error)}`);
      }
      if (path.length > 0) {
        log(`diag listFile(path): ${await this.tryList(path)}`);
      }
      try {
        const stat = fs.statSync(uri);
        log(`diag stat uri size=${stat.size} isDir=${stat.isDirectory()}`);
      } catch (error) {
        log(`diag stat uri failed: ${JSON.stringify(error)}`);
      }
      const startedAt: number = Date.now();
      const scanOptions: Record<string, Object> = { 'safTreeUris': [uri] };
      const result: string = await handler.scan(scanOptions);
      const cost: number = Date.now() - startedAt;
      const scan = JSON.parse(result) as Record<string, Object>;
      const tracks = scan['tracks'] as Record<string, Object>[];
      const total: number = tracks === undefined ? 0 : tracks.length;
      log(`scan cost=${cost}ms total=${total}`);
      if (tracks !== undefined) {
        for (let i = 0; i < tracks.length && i < 5; i++) {
          log(`${i}: ${tracks[i]['title']} | ${tracks[i]['artist']} | `
            + `${tracks[i]['duration']}ms | ${tracks[i]['contentUri']}`);
        }
      }
      this.writeProbe(lines);
    } catch (error) {
      log(`failed: ${JSON.stringify(error)}`);
      this.writeProbe(lines);
    }
  }

  private async tryList(target: string): Promise<string> {
    try {
      const names: string[] = await fs.listFile(target);
      return `ok ${names.length} entries, first=${names.length > 0 ? names[0] : ''}`;
    } catch (error) {
      const err = error as BusinessError;
      return `fail code=${err.code} msg=${err.message}`;
    }
  }

  private writeProbe(lines: string[]): void {
    try {
      const path: string = `${this.context.filesDir}/probe_local_audio.txt`;
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, lines.join('\n'));
      fs.closeSync(file);
    } catch (error) {
      hilog.error(DOMAIN, PROBE_TAG, 'write probe failed: %{public}s', JSON.stringify(error));
    }
  }

  /**
   * 热启动：应用在后台时点实况窗 / 锁屏卡片，走 onNewWant 而不是 onCreate。
   * 这里把参数转成事件，交给 Index 页面 → Web 打开播放页。
   */
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onNewWant');
    this.handleLaunchWant(want);
    this.handleCardActionWant(want, false);
  }

  private handleLaunchWant(want: Want): void {
    const open: string | undefined = want.parameters === undefined
      ? undefined : want.parameters['melune_open'] as string;
    if (open === undefined || open.length === 0) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'launch param melune_open=%{public}s', open);
    // 冷启动：页面还没起来，先存标记由 Index 首屏结束后消费
    LaunchIntent.requestOpenNowPlaying();
    // 热启动：页面已在，直接推事件
    try {
      this.context.eventHub.emit('melune.openNowPlaying');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'emit openNowPlaying failed: %{public}s', err.message);
    }
  }

  onDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onDestroy');
    this.stopHeartbeat();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageCreate');

    // 首帧底色：onWindowStageCreate 阶段主窗口常常还没就绪（1300002），
    // 这里单独兜住，失败也不影响后面的窗口配置与 loadContent。
    try {
      windowStage.getMainWindowSync().setWindowBackgroundColor('#0B1336');
    } catch (error) {
      const bgErr: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'early background skipped: %{public}s', bgErr.message);
    }

    windowStage.loadContent('pages/Index', (err: BusinessError) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, '%{public}s', 'Succeeded in loading the content.');
      // 内容加载完成时窗口已就绪，此时再配置沉浸式才有效
      this.applyImmersive(windowStage);
      // 部分机型在首帧后还会重置系统栏样式，稍后再补一次
      setTimeout(() => {
        this.applyImmersive(windowStage);
      }, 600);
    });
  }

  /**
   * 沉浸式窗口：内容铺满整屏（含状态栏与底部手势条），系统栏透明。
   * 页面自身的 --safe-top / --safe-bottom 由 EchoSystem.getInsets 提供真实像素，
   * 所以背景能延伸到屏幕边缘，不再出现系统栏白边。
   */
  private applyImmersive(windowStage: window.WindowStage): void {
    let win: window.Window;
    try {
      win = windowStage.getMainWindowSync();
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'getMainWindowSync failed: %{public}s', err.message);
      return;
    }

    try {
      win.setWindowBackgroundColor('#0B1336');
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'setWindowBackgroundColor failed: %{public}s', err.message);
    }

    win.setWindowLayoutFullScreen(true).then(() => {
      hilog.info(DOMAIN, TAG, '%{public}s', 'window layout full screen enabled');
    }).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'setWindowLayoutFullScreen failed: %{public}s %{public}s',
        String(error.code), error.message);
    });

    win.setWindowSystemBarProperties({
      statusBarColor: '#00000000',
      statusBarContentColor: '#FFFFFF',
      navigationBarColor: '#00000000',
      navigationBarContentColor: '#FFFFFF'
    }).then(() => {
      hilog.info(DOMAIN, TAG, '%{public}s', 'system bars set transparent');
    }).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'setWindowSystemBarProperties failed: %{public}s %{public}s',
        String(error.code), error.message);
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onWindowStageDestroy');
    // 比 onDestroy 更早，进程还没开始拆，先抢一次把卡片置为未播放（用户上滑杀后台走这条）
    this.markCardStopped();
  }

  /**
   * 系统深浅色切换：把 colorMode 变化通过 eventHub 交给 Index 页面的桥接对象，
   * 再由桥接推给 Web 的 EchoSystem.systemAppearanceChange 监听。
   * 不这样做的话，ArkWeb 的 prefers-color-scheme 只在页面加载时计算一次，
   * 应用内主题就会一直停在启动时的深浅状态。
   */
  onConfigurationUpdate(newConfig: Configuration): void {
    const isDark: boolean = newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    hilog.info(DOMAIN, TAG, 'configuration update, dark=%{public}s', String(isDark));
    try {
      this.context.eventHub.emit('melune.appearance', isDark);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'emit appearance failed: %{public}s', err.message);
    }
  }

  onForeground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onForeground');
    this.writeHeartbeat();
  }

  onBackground(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'Ability onBackground');
    this.writeHeartbeat();
  }
}
