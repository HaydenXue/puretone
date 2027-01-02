import { audio } from '@kit.AudioKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'MeluneRoute';

/**
 * 车载蓝牙路由观察者。
 *
 * 为什么需要它：车内连 A2DP 之后如果沿用上一次桌面/耳机上的音量（0.85），
 * 一上车就炸耳朵。用户在「设置 → 音频」里把「蓝牙连接默认 10%」打开后，
 * 一旦车机蓝牙接管输出，就由这里通知 Dart 把音量压到 10%，之后用户自己调。
 *
 * 只做「发现蓝牙输出接入」这件事，音量怎么写回播放器由 Dart 侧决定，
 * 免得原生和 Dart 各存一份音量互相打脸。
 */
export type AudioRouteHandler = (isBluetooth: boolean, name: string) => void;

export class MeluneAudioRoute {
  private static inst: MeluneAudioRoute | undefined = undefined;
  private started: boolean = false;
  private lastBluetooth: boolean = false;
  private handler: AudioRouteHandler | undefined = undefined;

  static instance(): MeluneAudioRoute {
    if (MeluneAudioRoute.inst === undefined) {
      MeluneAudioRoute.inst = new MeluneAudioRoute();
    }
    return MeluneAudioRoute.inst;
  }

  /** 幂等启动：设备增删都会重新判定一次当前输出是不是蓝牙。 */
  start(handler: AudioRouteHandler): void {
    this.handler = handler;
    if (this.started) {
      return;
    }
    try {
      const rm: audio.AudioRoutingManager = audio.getAudioManager().getRoutingManager();
      rm.on('deviceChange', audio.DeviceFlag.OUTPUT_DEVICES_FLAG,
        (action: audio.DeviceChangeAction) => {
        hilog.info(0x0D00, TAG,
          `deviceChange type=${action.type} count=${action.deviceDescriptors.length}`);
        this.evaluate();
      });
      this.started = true;
      this.evaluate();
      hilog.info(0x0D00, TAG, 'route watcher started');
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(0x0D00, TAG, `route watcher failed ${err.code} ${err.message}`);
    }
  }

  private async evaluate(): Promise<void> {
    try {
      const rm: audio.AudioRoutingManager = audio.getAudioManager().getRoutingManager();
      const devices: audio.AudioDeviceDescriptors =
        await rm.getDevices(audio.DeviceFlag.OUTPUT_DEVICES_FLAG);
      let isBt: boolean = false;
      let name: string = '';
      for (const d of devices) {
        if (d.deviceType === audio.DeviceType.BLUETOOTH_A2DP ||
          d.deviceType === audio.DeviceType.BLUETOOTH_SCO) {
          isBt = true;
          name = d.name;
          break;
        }
      }
      const changed: boolean = isBt !== this.lastBluetooth;
      this.lastBluetooth = isBt;
      // 只在「蓝牙输出接入/断开」这个跳变上通知，别在设备增删的抖动里反复压低音量，
      // 否则用户刚在车里调上去的音量会被下一次 deviceChange 打回 10%。
      if (changed && this.handler !== undefined) {
        this.handler(isBt, name);
      }
      if (isBt) {
        hilog.info(0x0D00, TAG, `bluetooth output active: ${name}`);
      }
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(0x0D00, TAG, `evaluate failed ${err.code} ${err.message}`);
    }
  }
}
