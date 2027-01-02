import { FlutterEngine } from '@ohos/flutter_ohos';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'MeluneEngineRef';

/**
 * 引擎引用持有者。
 *
 * 系统返回键（含左右边缘返回手势）先到 ArkUI 页面层的 onBackPress，而 Flutter 的返回语义只能
 * 由引擎的 NavigationChannel 触发（popRoute -> Dart 侧 Navigator.maybePop / PopScope）。
 * 页面拿不到 FlutterEngine，所以由 EntryAbility 在 configureFlutterEngine 时把引擎登记到这里。
 */
class MeluneEngineRefHolder {
  private engine: FlutterEngine | undefined = undefined;

  attach(engine: FlutterEngine): void {
    this.engine = engine;
    hilog.info(0x0D00, TAG, 'engine attached');
  }

  detach(): void {
    this.engine = undefined;
    hilog.info(0x0D00, TAG, 'engine detached');
  }

  isReady(): boolean {
    return this.engine !== undefined;
  }

  /**
   * 把一次返回动作交给 Flutter。
   * @returns true 表示已投递（由 Dart 侧决定是关播放页、关浮层还是退到桌面）
   */
  popRoute(): boolean {
    const engine: FlutterEngine | undefined = this.engine;
    if (engine === undefined) {
      hilog.warn(0x0D00, TAG, 'back pressed but engine not ready');
      return false;
    }
    try {
      const nav = engine.getNavigationChannel();
      if (nav === undefined || nav === null) {
        hilog.warn(0x0D00, TAG, 'navigation channel unavailable');
        return false;
      }
      nav.popRoute();
      hilog.info(0x0D00, TAG, 'back -> popRoute');
      return true;
    } catch (err) {
      hilog.error(0x0D00, TAG, 'popRoute failed: %{public}s', JSON.stringify(err));
      return false;
    }
  }
}

export const MeluneEngineRef: MeluneEngineRefHolder = new MeluneEngineRefHolder();
