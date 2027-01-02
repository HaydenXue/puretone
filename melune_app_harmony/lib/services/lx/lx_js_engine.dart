import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:melune_v3/services/lx/lx_shim_js.dart';

/// 鸿蒙侧 JS 沙箱的 Dart 门面。
///
/// 原生侧（`MeluneLxRuntime`）用 ArkWeb 隐藏 Web 当引擎，本类负责：
/// 1. 注入 [kLxShimScript] 把 `lx.*` 兼容层铺好；
/// 2. `load` 把一段音源脚本塞进去并拿回 `inited` 结果；
/// 3. `request` 发一条洛雪 request 事件（musicUrl / lyric / pic …），等脚本应答。
class LxJsEngine {
  LxJsEngine._();

  static final LxJsEngine instance = LxJsEngine._();

  static const MethodChannel _channel = MethodChannel(
    'com.xhd2005.puretone.v3/lx_js',
  );

  bool _booted = false;
  bool _booting = false;
  int _callSeq = 0;
  final Map<String, Completer<Map<String, dynamic>?>> _waiters = {};

  /// 真实社区音源通常在 `lx.send(EVENT_NAMES.inited)` 前先 await 远程信息，
  /// 所以 inited 是异步到的，这里单独等它一次。
  Completer<Map<String, dynamic>?>? _initedWaiter;

  bool get isBooted => _booted;

  Future<void> _ensureHandler() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'lxEvent') return null;
      final args = (call.arguments as Map?)?.cast<Object?, Object?>() ?? {};
      final callId = '${args['callId'] ?? ''}';
      final raw = '${args['result'] ?? ''}';
      if (callId == 'inited') {
        final waiter = _initedWaiter;
        _initedWaiter = null;
        if (waiter == null || waiter.isCompleted) return null;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final data = decoded['inited'];
            waiter.complete(
              data is Map ? Map<String, dynamic>.from(data) : null,
            );
          } else {
            waiter.complete(null);
          }
        } catch (_) {
          waiter.complete(null);
        }
        return null;
      }
      final waiter = _waiters.remove(callId);
      if (waiter == null || waiter.isCompleted) return null;
      try {
        final decoded = jsonDecode(raw);
        waiter.complete(
          decoded is Map ? Map<String, dynamic>.from(decoded) : {'raw': raw},
        );
      } catch (_) {
        waiter.complete({'raw': raw});
      }
      return null;
    });
  }

  /// 唤醒沙箱并注入兼容层。重复调用安全。
  Future<bool> boot() async {
    if (_booted) return true;
    if (_booting) {
      // 等正在进行的启动完成
      for (var i = 0; i < 40 && _booting; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      return _booted;
    }
    _booting = true;
    try {
      await _ensureHandler();
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('boot');
      final ready = res?['ready'] == true;
      if (!ready) {
        debugPrint('[LX] sandbox boot timeout');
        return false;
      }
      final injected = await evalRaw(kLxShimScript);
      _booted = injected != null && !injected.startsWith('ERROR');
      debugPrint('[LX] sandbox booted shim=$injected');
      return _booted;
    } catch (e) {
      debugPrint('[LX] boot failed: $e');
      return false;
    } finally {
      _booting = false;
    }
  }

  /// 直接跑一段 JS，返回执行结果字符串（`ERROR:` 前缀表示抛了异常）。
  Future<String?> evalRaw(String code) async {
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>('eval', {
        'code': code,
      });
      if (res == null) return null;
      if (res['ok'] != true) return 'ERROR:${res['error'] ?? 'eval failed'}';
      return _unwrap('${res['result'] ?? ''}');
    } catch (e) {
      return 'ERROR:$e';
    }
  }

  /// 装载一段音源脚本，返回 `{ok, inited, error}`。
  Future<Map<String, dynamic>> loadScript(
    String code, {
    Map<String, dynamic> info = const {},
    String id = '',
    Duration initTimeout = const Duration(seconds: 12),
  }) async {
    if (!await boot()) {
      return {'ok': false, 'error': 'sandbox 未就绪'};
    }
    _activeId = id;
    final payload = jsonEncode(info);
    _initedWaiter = Completer<Map<String, dynamic>?>();
    final raw = await evalRaw(
      'window.__lxHost.load(${_jsString(code)}, ${_jsString(payload)})',
    );
    if (raw == null || raw.startsWith('ERROR')) {
      _initedWaiter = null;
      return {'ok': false, 'error': raw ?? 'no result'};
    }
    Map<String, dynamic>? result;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        result = Map<String, dynamic>.from(decoded);
      } else {
        result = {'ok': false, 'error': 'bad result'};
      }
    } catch (_) {
      result = {'ok': false, 'error': raw};
    }
    if (result['ok'] != true) {
      _initedWaiter = null;
      return result;
    }
    if (result['inited'] is Map) {
      _initedWaiter = null;
      return result;
    }
    // 同步 inited 没拿到 → 等脚本异步上报
    try {
      final asyncInited = await _initedWaiter!.future.timeout(initTimeout);
      if (asyncInited == null) {
        return {'ok': false, 'error': '脚本没有上报 inited（缺 lx.send(EVENT_NAMES.inited)）'};
      }
      return {'ok': true, 'inited': asyncInited};
    } on TimeoutException {
      return {'ok': false, 'error': '脚本初始化超时（${initTimeout.inSeconds}s 内没有上报 inited）'};
    } finally {
      _initedWaiter = null;
    }
  }

  /// 同一个沙箱页面里只有一份脚本在跑。要问某个源，得先把它重新装进去。
  String _activeId = '';

  Future<bool> ensureScript(String id, String code) async {
    if (id.isNotEmpty && id == _activeId) return true;
    final res = await loadScript(code, id: id);
    return res['ok'] == true;
  }

  /// 发一条洛雪 request 事件并等应答（musicUrl / lyric / pic）。
  Future<Map<String, dynamic>?> request(
    String action,
    Map<String, dynamic> info, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (!await boot()) return null;
    final callId = 'c${++_callSeq}';
    final completer = Completer<Map<String, dynamic>?>();
    _waiters[callId] = completer;
    final infoJson = jsonEncode(info);
    final raw = await evalRaw(
      'window.__lxHost.request(${_jsString(callId)}, ${_jsString(action)}, ${_jsString(infoJson)})',
    );
    if (raw != null && raw.startsWith('ERROR')) {
      _waiters.remove(callId);
      return {'error': raw};
    }
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _waiters.remove(callId);
      return null;
    }
  }

  Future<String?> inited() => evalRaw('window.__lxHost.inited()');

  /// 借沙箱的日志通道往 hilog 打一条（release 里 debugPrint 看不到，这个一定看得到）。
  Future<void> logVia(String message) async {
    try {
      await evalRaw(
        'window.meluneLx && window.meluneLx.log("info", ${_jsString(message)})',
      );
    } catch (_) {}
  }

  static String _jsString(String raw) {
    final encoded = jsonEncode(raw);
    // JSON 字符串就是合法 JS 字符串字面量
    return encoded;
  }

  /// ArkWeb 的 `runJavaScriptExt` 会把字符串结果按 JSON 再编码一次（外面多一层
  /// 引号和转义），这里剥掉那层壳，拿到脚本真正的返回值。
  static String _unwrap(String text) {
    if (text.length < 2) return text;
    if (text.startsWith('"') && text.endsWith('"')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is String) return decoded;
      } catch (_) {
        // 不是合法 JSON 字符串字面量，保持原样
      }
    }
    return text;
  }
}
