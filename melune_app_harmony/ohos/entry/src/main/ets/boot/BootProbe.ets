/**
 * 冷启计时探针（ArkTS 侧）。
 *
 * 全部用 `Date.now()`（系统墙钟毫秒），和 Dart 侧 `DateTime.now()` 同一个时间基，
 * 所以 Dart 拿到这些值后可以直接相减，算出「ability 拉起 → 引擎创建 → 首页挂载 →
 * 隐藏 Web 沙箱就位」各段耗时，不用再靠 hilog 猜。
 */
export class BootProbe {
  /** Ability.onCreate 进入时刻 */
  static abilityMs: number = 0;
  /** onWindowStageCreate 进入时刻 */
  static windowStageMs: number = 0;
  /** FlutterEngine 创建完成（configureFlutterEngine 进） */
  static engineMs: number = 0;
  /** Index 页面 aboutToAppear 时刻（首个 ArkTS 帧开始） */
  static indexMs: number = 0;
  /** 洛雪 .js 沙箱 WebView 就位 */
  static webLxMs: number = 0;
  /** 插件 .js 沙箱 WebView 就位 */
  static webPluginMs: number = 0;
}
