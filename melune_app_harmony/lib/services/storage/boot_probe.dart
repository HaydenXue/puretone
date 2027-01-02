import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../native/native_bridges.dart';

/// 冷启计时探针（Dart 侧）。
///
/// 目的：把「冷启到底慢在哪」变成可读数字，而不是靠体感。打点全部基于
/// `DateTime.now()` 毫秒，最终和 ArkTS 侧 `BootProbe` 的墙钟对齐后一起写进
/// prefs 的 `v3.bootProbe`，`hdc file recv` 拉下来就能看每段耗时：
///
/// - `native.abilityMs` → ability 拉起（负数＝发生在 Dart 入口之前）
/// - `native.engineMs`  → FlutterEngine 建好
/// - `native.indexMs`   → ArkTS 首帧开始挂载
/// - `native.webLxMs`   → 洛雪 Web 沙箱就位
/// - `dart_main`        → Dart 入口
/// - `first_frame`      → 首个 Flutter 帧（postFrame）
/// - `prefs_loaded`     → 本地偏好读完
/// - `snapshot_restored`→ 冷启快照铺完
/// - `init_done`        → AppState 初始化收尾
/// - `home_ready`       → 首页网络数据回来（榜单/新歌/每日推荐）
///
/// 只在启动阶段写 4 次 prefs（不做持续埋点），对启动本身几乎没有成本。
class MeluneBootProbe {
  MeluneBootProbe._();

  static final Map<String, int> _marks = <String, int>{};
  static int _startMs = 0;
  static int _flushes = 0;

  /// 记录一个打点（同名只记第一次）。
  static void mark(String name) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_startMs == 0) _startMs = now;
    if (_marks.containsKey(name)) return;
    _marks[name] = now;
    // 首帧 / 初始化收尾 / 首页数据 / 沙箱就位 各落一次盘
    const flushPoints = <String>{
      'first_frame',
      'init_done',
      'home_ready',
      'sandbox_ready',
    };
    if (flushPoints.contains(name) && _flushes < 4) {
      _flushes++;
      // 不 await：写盘不能挡住启动路径
      _flush();
    }
  }

  static Map<String, int> get marks => Map<String, int>.unmodifiable(_marks);

  static Future<void> _flush() async {
    try {
      final native = await MeluneNativeSystem.instance.bootProbe();
      final payload = <String, dynamic>{
        'at': DateTime.now().toIso8601String(),
        'dart': <String, int>{
          for (final e in _marks.entries) e.key: e.value - _startMs,
        },
        'native': <String, int>{
          for (final e in native.entries)
            if (e.value > 0) e.key: e.value - _startMs,
        },
      };
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('v3.bootProbe', jsonEncode(payload));
    } catch (_) {}
  }
}
