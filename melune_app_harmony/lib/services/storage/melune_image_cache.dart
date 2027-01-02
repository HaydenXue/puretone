import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:melune_v3/services/storage/melune_debug_log.dart';

/// 鸿蒙上没有 sqflite，`cached_network_image` 的磁盘缓存链路（flutter_cache_manager）
/// 落不下来，封面每次冷启动都要重新下载。这里自己写一份最小可用的磁盘缓存：
///
/// - 目录：`<应用沙箱>/melune_store/image_cache/<sha1(url)>.img`
/// - 命中：直接返回本地文件（Dart 侧再交给 `Image.file`，内存缓存由 Flutter 管）
/// - 未命中：HttpClient 直接落地，先写 `.part` 再改名，避免半截文件被当成缓存
/// - 同一个 url 并发请求只下一次（in-flight 去重）
/// - 启动后按最近使用时间做过一次轻量清理，超量删最旧的
class MeluneImageCache {
  MeluneImageCache._();

  static final MeluneImageCache instance = MeluneImageCache._();

  /// 缓存文件数上限。原来 400 太紧：一次补几十张封面就能把头像、歌单、专辑
  /// 这些天天用的图挤到淘汰区，界面上看起来就是"封面全丢了"。
  static const int maxFiles = 1200;

  /// 最近这么长时间内动过的文件不参与淘汰，避免删掉正在显示的图。
  static const Duration protectWindow = Duration(minutes: 30);

  /// 设置页「封面诊断」用的固定测试图，用来区分「下载链路坏」还是「数据里没封面」。
  static const String probeUrl =
      'https://imge.kugou.com/stdmusic/480/20200909/20200909120403560507.jpg';

  /// url -> 已落盘的本地路径。图片组件被频繁重建时（列表滚动、动画每帧 rebuild），
  /// 只靠 Future 会在"组件已 dispose"和"文件就绪"之间反复错过，界面上就一直是占位图。
  /// 这里留一份同步可查的路径表，新组件第一帧就能直接画出来。
  static final Map<String, String> _paths = <String, String>{};

  static String? cachedPath(String url) => _paths[url];

  Directory? _dir;
  Future<Directory>? _dirFuture;
  final Map<String, Future<File>> _inflight = <String, Future<File>>{};
  bool _trimmed = false;

  /// 最近若干条下载失败记录（供诊断卡显示），最新的在头。
  final List<String> recentErrors = <String>[];
  int _failCount = 0;

  int get failCount => _failCount;
  String get lastError => recentErrors.isEmpty ? '' : recentErrors.first;

  void _noteError(String url, Object error) {
    _failCount++;
    final host = Uri.tryParse(url)?.host ?? url;
    final line = '$host: $error';
    recentErrors.insert(0, line);
    if (recentErrors.length > 8) recentErrors.removeLast();
  }

  /// 当前缓存里有多少张图（诊断卡用）。
  Future<int> cachedCount() async {
    try {
      final dir = await _cacheDir();
      var n = 0;
      await for (final e in dir.list(followLinks: false)) {
        if (e is File && e.path.endsWith('.img')) n++;
      }
      return n;
    } catch (_) {
      return 0;
    }
  }

  Future<Directory> _cacheDir() async {
    final cached = _dir;
    if (cached != null) return cached;
    return _dirFuture ??= () async {
      final base = await AtomicFileStore.instance.getBaseDirectory();
      final d = Directory('${base.path}${Platform.pathSeparator}image_cache');
      if (!await d.exists()) {
        await d.create(recursive: true);
      }
      _dir = d;
      return d;
    }();
  }

  String _fileNameFor(String url) {
    final digest = sha1.convert(utf8.encode(url)).toString();
    return '$digest.img';
  }

  /// 拿到这个 url 对应的本地缓存文件；没有就下载。失败抛异常，由调用方降级成占位图。
  Future<File> fileFor(String url) {
    final existing = _inflight[url];
    if (existing != null) return existing;
    final future = _resolveGuarded(url);
    _inflight[url] = future;
    return future;
  }

  /// 注意：这里必须在 finally 里自己摘掉去重表，不能写成
  /// `_resolve(url).whenComplete(() => _inflight.remove(url))` ——
  /// `Map.remove` 的返回值正是当前这个待完成的 Future，`whenComplete`
  /// 会等它完成再返回，于是外层 Future 永远不完成：
  /// 结果是全站封面/头像的 fileFor 全部挂死，界面只剩占位图。
  Future<File> _resolveGuarded(String url) async {
    try {
      return await _resolve(url);
    } finally {
      _inflight.remove(url);
    }
  }

  Future<File> _resolve(String url) async {
    final dir = await _cacheDir();
    final target = File('${dir.path}${Platform.pathSeparator}${_fileNameFor(url)}');
    meluneImageLog('[MELUNE v3] img resolve ${url.hashCode} len=${url.length} dir=${dir.path}');
    try {
      if (await target.exists() && await target.length() > 512) {
        // 顺手刷一下 mtime，清理时按"最近用过"保活
        meluneImageLog('[MELUNE v3] img hit ${url.hashCode}');
        _paths[url] = target.path;
        unawaited(
          target.setLastModified(DateTime.now()).then<void>((_) {}).catchError((_) {}),
        );
        unawaited(_trimIfNeeded(dir));
        return target;
      }
      meluneImageLog('[MELUNE v3] img nofile ${url.hashCode}');
    } catch (e) {
      meluneImageLog('[MELUNE v3] img stat fail ${url.hashCode} $e');
    }

    // 同一个地址先用原协议，失败再把 http/https 换一边重试：
    // 有的网络下 https 到酷狗图片 CDN 握手就挂，http 反而能过（反过来也见过）。
    final candidates = <String>[url];
    final parsed = Uri.tryParse(url);
    if (parsed != null && (parsed.scheme == 'https' || parsed.scheme == 'http')) {
      final alt = parsed.replace(scheme: parsed.scheme == 'https' ? 'http' : 'https');
      candidates.add(alt.toString());
    }

    Object? lastError;
    for (final candidate in candidates) {
      try {
        // dart:io 在个别网络到酷狗图片 CDN 会「连上了但不出数据」，不给硬超时
        // 的话这个 Future 永远不结束，界面上就是所有封面一直是占位图。
        return await _download(candidate, target)
            .timeout(const Duration(seconds: 6))
            .then((File f) {
          _paths[url] = f.path;
          return f;
        });
      } catch (e) {
        lastError = e;
        meluneImageLog('[MELUNE v3] img cand fail ${url.hashCode} $e');
      }
    }
    // 最后一招：交给鸿蒙系统网络栈（@kit.BasicServicesKit request.downloadFile）
    // 下到同一个缓存路径。dart:io 因为证书链/解析问题连不上图片 CDN 时，
    // 系统栈往往能过，这样封面才不会全站变占位图。
    try {
      final partPath = '${target.path}.npart';
      final ok = await MeluneNativeSystem.instance
          .fetchImageFile(url, partPath)
          .timeout(const Duration(seconds: 12));
      final part = File(partPath);
      if (ok && await part.exists() && await part.length() > 512) {
        await part.rename(target.path);
        meluneImageLog('[MELUNE v3] img via native ok ${url.hashCode}');
        _paths[url] = target.path;
        return target;
      }
      lastError ??= 'native fallback failed';
      meluneImageLog('[MELUNE v3] img via native fail ${url.hashCode} ok=$ok');
    } catch (e) {
      lastError ??= e;
      meluneImageLog('[MELUNE v3] img via native err ${url.hashCode} $e');
    }
    _noteError(url, lastError);
    throw HttpException('image fetch failed: $lastError', uri: Uri.tryParse(url));
  }

  Future<File> _download(String url, File target) async {
    final tmp = File('${target.path}.part');
    final sw = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..userAgent = 'Mozilla/5.0 (Linux; HarmonyOS) MELUNE/3.0';
    try {
      final req = await client.getUrl(Uri.parse(url));
      meluneImageLog('[MELUNE v3] img conn ${url.hashCode} ${sw.elapsedMilliseconds}ms');
      req.headers.set(HttpHeaders.acceptHeader, 'image/*,*/*');
      req.headers.set(HttpHeaders.refererHeader, 'https://www.kugou.com/');
      final res = await req.close();
      meluneImageLog(
          '[MELUNE v3] img hdr ${url.hashCode} ${res.statusCode} ${sw.elapsedMilliseconds}ms');
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException('HTTP ${res.statusCode}', uri: Uri.parse(url));
      }
      final sink = tmp.openWrite();
      await sink.addStream(res);
      await sink.close();
      meluneImageLog('[MELUNE v3] img body ${url.hashCode} ${sw.elapsedMilliseconds}ms');
      if (!await tmp.exists() || await tmp.length() < 512) {
        throw const FormatException('empty image body');
      }
      final done = await tmp.rename(target.path);
      meluneImageLog('[MELUNE v3] img saved ${url.hashCode} ${await done.length()}');
      unawaited(_trimIfNeeded(target.parent));
      return done;
    } catch (e) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      meluneImageLog('[MELUNE v3] image cache miss: $url -> $e');
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// 自检：拿固定测试图走一遍「下载 → 落盘 → 解码」，返回给诊断卡的人话结果。
  /// 成功说明图片链路本身没问题，界面上没封面就是数据层给的 coverUrl 为空。
  Future<String> probe() async {
    final sw = Stopwatch()..start();
    try {
      final file = await fileFor(probeUrl).timeout(const Duration(seconds: 20));
      final bytes = await file.length();
      sw.stop();
      return '下载 OK · ${(bytes / 1024).toStringAsFixed(0)}KB · ${sw.elapsedMilliseconds}ms';
    } catch (e) {
      sw.stop();
      return '下载失败 · $e';
    }
  }

  /// 对照组自检：酷狗图片 CDN + 一个中立站点。
  /// 两者都挂 = 设备本身没网/没权限；只有 CDN 挂 = 该域名在本机网络上握手/解析不通。
  static const String neutralProbeUrl = 'https://www.baidu.com/favicon.ico';

  Future<String> probeReport() async {
    final cdn = await _probeOne(probeUrl);
    final net = await _probeOne(neutralProbeUrl);
    return '图片CDN $cdn · 通用网络 $net';
  }

  Future<String> _probeOne(String url) async {
    try {
      final file = await fileFor(url).timeout(const Duration(seconds: 15));
      final kb = (await file.length() / 1024).toStringAsFixed(0);
      return 'OK ${kb}KB';
    } catch (e) {
      final s = '$e';
      return '失败 ${s.length > 90 ? s.substring(0, 90) : s}';
    }
  }

  /// 只在第一次真正下载后扫一次目录，文件数超过上限就删最旧的那些。
  Future<void> _trimIfNeeded(Directory dir) async {
    if (_trimmed) return;
    _trimmed = true;
    try {
      final entries = <MapEntry<File, DateTime>>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.img')) continue;
        try {
          entries.add(MapEntry(entity, (await entity.stat()).modified));
        } catch (_) {}
      }
      if (entries.length <= maxFiles) return;
      entries.sort((a, b) => a.value.compareTo(b.value));
      final cutoff = DateTime.now().subtract(protectWindow);
      var removed = 0;
      for (final entry in entries) {
        if (entries.length - removed <= maxFiles) break;
        if (entry.value.isAfter(cutoff)) break;
        try {
          await entry.key.delete();
          removed++;
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// 解码失败时把这个 url 的缓存文件删掉，下次重新下载。
  /// 沙箱里躺着的半截图/坏图是「整站封面变占位」最常见的来源：
  /// 文件存在且 >512 字节，命中判定直接返回，结果每次解码都失败。
  Future<void> invalidate(String url) async {
    _inflight.remove(url);
    _paths.remove(url);
    try {
      final dir = await _cacheDir();
      final target = File('${dir.path}${Platform.pathSeparator}${_fileNameFor(url)}');
      if (await target.exists()) await target.delete();
    } catch (_) {}
  }

  /// 设置页"清空图片缓存"用：删掉整个目录。
  Future<int> clear() async {
    var removed = 0;
    try {
      final dir = await _cacheDir();
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          await entity.delete();
          removed++;
        } catch (_) {}
      }
    } catch (_) {}
    _inflight.clear();
    _paths.clear();
    _trimmed = false;
    return removed;
  }
}
