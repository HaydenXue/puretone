import { notificationManager } from '@kit.NotificationKit';
import { wantAgent, WantAgent, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BridgeEmitter } from './BridgeTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'MeluneLyricCard';
const BUNDLE_NAME: string = 'com.melune.player';
const NOTIFY_ID: number = 20260226;

const ACTION_PLAY_PAUSE: string = 'com.melune.player.action.PLAY_PAUSE';
const ACTION_NEXT: string = 'com.melune.player.action.NEXT';
const ACTION_PREV: string = 'com.melune.player.action.PREV';

/**
 * 锁屏 / 通知栏的"实时歌词卡"。
 *
 * AVSession 的媒体卡只显示歌名和歌手，系统不渲染歌词（AVMetadata.singleLyricText 本机不生效），
 * 所以这里用一条常驻通知承载歌词：卡片正文 = 当前歌词行，跟着播放逐行刷新，
 * 带 上一首 / 播放暂停 / 下一首 三个按钮，点卡片进播放页。
 *
 * 优先尝试"实况窗通知"模板（SlotType.LIVE_VIEW + NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW，
 * 系统会把胶囊放到状态栏/锁屏顶部）；模板或权益不被接受时自动退回普通常驻通知，
 * 内容一模一样，只是没有胶囊。
 */
export class LyricCard {
  /**
   * 通知栏常驻歌词已按用户要求下线（r18）。
   * 这里只保留一个清理入口：把旧版本留在通知栏里的那条通知撤掉。
   */
  static clearStale(): void {
    notificationManager.cancel(NOTIFY_ID).then(() => {
      hilog.info(DOMAIN, TAG, 'stale lyric notification cleared');
    }).catch((error: BusinessError) => {
      hilog.info(DOMAIN, TAG, 'no stale lyric notification (%{public}d)', error.code);
    });
  }

  private context: common.UIAbilityContext | null = null;
  private emitter: BridgeEmitter | null = null;
  private notifyEnabled: boolean = false;
  private enableChecked: boolean = false;
  private enableRequested: boolean = false;
  private blocked: boolean = false;
  private permissionAsked: boolean = false;
  // 实况窗通知模板只有系统应用能用（真机 publish 报 202 Not system application），故默认关闭
  private liveViewOk: boolean = false;
  private title: string = '';
  private artist: string = '';
  private lyric: string = '';
  private playing: boolean = false;
  private durationMs: number = 0;
  private lastPushAt: number = 0;
  private lastLine: string = '';

  attach(context: common.UIAbilityContext, emitter: BridgeEmitter): void {
    this.context = context;
    this.emitter = emitter;
  }

  async onTrack(title: string, artist: string, playing: boolean, durationMs: number): Promise<void> {
    this.title = title;
    this.artist = artist;
    this.playing = playing;
    this.durationMs = durationMs;
    this.lyric = '';
    this.lastLine = '';
    await this.push(true);
  }

  async onLyric(line: string): Promise<void> {
    if (line === this.lyric) {
      return;
    }
    this.lyric = line;
    // 歌词一行一行刷，200ms 内合并，避免系统通知限流
    await this.push(false);
  }

  async onPlayState(playing: boolean): Promise<void> {
    if (playing === this.playing) {
      return;
    }
    this.playing = playing;
    await this.push(true);
  }

  async cancel(): Promise<void> {
    try {
      await notificationManager.cancel(NOTIFY_ID);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'cancel failed code=%{public}d %{public}s', err.code, err.message);
    }
  }

  private async push(force: boolean): Promise<void> {
    const ctx = this.context;
    if (ctx === null || this.title.length === 0 || this.blocked) {
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastPushAt < 200 && this.lyric === this.lastLine) {
      return;
    }
    this.lastPushAt = now;
    this.lastLine = this.lyric;
    const line: string = this.lyric.length > 0
      ? this.lyric
      : (this.playing ? '播放中' : '已暂停');
    try {
      const agent: WantAgent = await this.buildOpenAgent();
      const buttons: Array<notificationManager.NotificationActionButton> =
        await this.buildActionButtons();
      if (this.liveViewOk) {
        try {
          await notificationManager.publish(this.buildLiveViewRequest(line, agent, buttons));
          return;
        } catch (error) {
          const err: BusinessError = error as BusinessError;
          // 模板/权益不被接受：退化成普通通知，只试一次
          this.liveViewOk = false;
          hilog.warn(DOMAIN, TAG, 'live view notification rejected code=%{public}d %{public}s',
            err.code, err.message);
        }
      }
      await notificationManager.publish(this.buildTextRequest(line, agent, buttons));
      hilog.info(DOMAIN, TAG, 'publish ok line=%{public}s', this.clip(line, 24));
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'publish failed code=%{public}d %{public}s', err.code, err.message);
      if (err.code === 1600004 || err.code === 201) {
        // 通知未授权：弹一次授权框（不 await，避免把播放链路堵住），下次歌词行再试
        this.blocked = true;
        this.requestPermissionOnce(ctx);
      }
    }
  }

  /** 授权框是模态的，绝不能 await：等用户点了才回来的话，歌词推送就全卡在这 */
  private requestPermissionOnce(ctx: common.UIAbilityContext): void {
    if (this.permissionAsked) {
      return;
    }
    this.permissionAsked = true;
    notificationManager.requestEnableNotification(ctx).then(() => {
      hilog.info(DOMAIN, TAG, 'notification permission granted');
      this.blocked = false;
    }).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'requestEnableNotification failed code=%{public}d %{public}s',
        error.code, error.message);
    });
  }

  private buildLiveViewRequest(line: string, agent: WantAgent,
    buttons: Array<notificationManager.NotificationActionButton>): notificationManager.NotificationRequest {
    const capsule: notificationManager.NotificationCapsule = {
      title: this.clip(this.title, 12),
      backgroundColor: '#FF14141C'
    };
    const button: notificationManager.NotificationButton = {
      names: ['上一首', this.playing ? '暂停' : '播放', '下一首']
    };
    const content: notificationManager.NotificationContent = {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
      systemLiveView: {
        title: this.clip(`${this.title} · ${this.artist}`, 40),
        text: this.clip(line, 60),
        typeCode: 4,
        capsule: capsule,
        button: button
      }
    };
    const request: notificationManager.NotificationRequest = {
      id: NOTIFY_ID,
      content: content,
      wantAgent: agent,
      actionButtons: buttons,
      notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
      isOngoing: true,
      tapDismissed: true
    };
    return request;
  }

  private buildTextRequest(line: string, agent: WantAgent,
    buttons: Array<notificationManager.NotificationActionButton>): notificationManager.NotificationRequest {
    const content: notificationManager.NotificationContent = {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
      normal: {
        title: this.clip(`${this.title} · ${this.artist}`, 40),
        text: this.clip(line, 60),
        additionalText: this.playing ? '播放中' : '已暂停'
      }
    };
    const request: notificationManager.NotificationRequest = {
      id: NOTIFY_ID,
      content: content,
      wantAgent: agent,
      actionButtons: buttons,
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      isOngoing: true,
      tapDismissed: true
    };
    return request;
  }

  private async buildActionButtons(): Promise<Array<notificationManager.NotificationActionButton>> {
    const list: Array<notificationManager.NotificationActionButton> = [
      { title: '上一首', wantAgent: await this.buildEventAgent(ACTION_PREV, 5001) },
      {
        title: this.playing ? '暂停' : '播放',
        wantAgent: await this.buildEventAgent(ACTION_PLAY_PAUSE, 5002)
      },
      { title: '下一首', wantAgent: await this.buildEventAgent(ACTION_NEXT, 5003) }
    ];
    return list;
  }

  private async buildOpenAgent(): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: BUNDLE_NAME,
          abilityName: 'EntryAbility',
          parameters: { melune_open: 'nowplaying' }
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 5101,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private async buildEventAgent(action: string, requestCode: number): Promise<WantAgent> {
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: BUNDLE_NAME, action: action }],
      actionType: wantAgent.OperationType.SEND_COMMON_EVENT,
      requestCode: requestCode,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }

  private clip(text: string, max: number): string {
    if (text.length <= max) {
      return text;
    }
    return `${text.substring(0, max - 1)}…`;
  }
}
