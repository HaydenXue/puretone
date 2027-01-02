import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:melune_v3/services/native/native_bridges.dart';

/// Crash-safe, cross-platform atomic file persistence store (`write .tmp -> backup .bak -> rename`).
/// Moves large JS plugin bundles and 3,000+ track playlist caches OUT of `SharedPreferences` XML
/// so Android overlay updates (`adb install -r` / OTA) NEVER suffer XML truncation or data loss!
class AtomicFileStore {
  AtomicFileStore._();
  static final AtomicFileStore instance = AtomicFileStore._();

  Directory? _overrideBaseDir;
  Future<Directory>? _resolvedDirFuture;

  @visibleForTesting
  void setTestBaseDirectory(Directory? dir) {
    _overrideBaseDir = dir;
    _resolvedDirFuture = null;
  }

  Future<Directory> getBaseDirectory() async {
    final testDir = _overrideBaseDir;
    if (testDir != null) {
      if (!await testDir.exists()) await testDir.create(recursive: true);
      return testDir;
    }
    return _resolvedDirFuture ??= _resolvePlatformBaseDir();
  }

  Future<Directory> _resolvePlatformBaseDir() async {
    // 鸿蒙也要落到应用沙箱：原来只有 Android 走原生目录，鸿蒙会掉到
    // systemTemp 下，缓存（我喜欢/歌单/本地曲库副本）随时可能被系统清掉。
    if (!kIsWeb && (Platform.isAndroid || Platform.operatingSystem == 'ohos')) {
      // 冷启早期（尤其卡片把进程拉起来的那一次）原生这边可能还没准备好，
      // getAppDataDir 会短暂返回空串。此时直接退回 systemTemp 会把整份 store
      // 指向另一个目录 —— 上次会话（队列/封面）就等于「读不到」，桌面卡片的
      // 红心/下一首补执行也就找不到歌。这里重试几次等原生就绪。
      var nativePath = await MeluneNativeSystem.instance.getAppDataDir();
      for (var i = 0; i < 12 && nativePath.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        nativePath = await MeluneNativeSystem.instance.getAppDataDir();
      }
      debugPrint('[store] base dir resolved native=${nativePath}');
      if (nativePath.isNotEmpty) {
        final d = Directory('$nativePath${Platform.pathSeparator}melune_store');
        if (!await d.exists()) await d.create(recursive: true);
        return d;
      }
    }
    if (!kIsWeb && Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ??
          Platform.environment['LOCALAPPDATA'] ??
          Directory.systemTemp.path;
      final d = Directory('$appData${Platform.pathSeparator}MELUNE${Platform.pathSeparator}store');
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }
    if (!kIsWeb && Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
      final d = Directory('$home/Library/Application Support/MELUNE/store');
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }
    if (!kIsWeb && (Platform.isLinux || Platform.isIOS)) {
      final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
      final d = Directory('$home/.melune/store');
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }
    final d = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}melune_store');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  Future<File> _fileFor(String relativePath) async {
    final base = await getBaseDirectory();
    final safeRel = relativePath
        .replaceAll('\\', '/')
        .split('/')
        .where((s) => s.isNotEmpty && s != '..')
        .join(Platform.pathSeparator);
    final file = File('${base.path}${Platform.pathSeparator}$safeRel');
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  /// Atomically writes UTF-8 text: write to `.tmp` (flushed) -> rotate existing to `.bak` -> rename `.tmp` to target.
  Future<bool> writeTextAtomic(String relativePath, String content) async {
    if (kIsWeb) return false;
    try {
      final target = await _fileFor(relativePath);
      final tmp = File('${target.path}.tmp');
      final bak = File('${target.path}.bak');
      await tmp.writeAsString(content, flush: true);
      if (await target.exists()) {
        try {
          if (await bak.exists()) await bak.delete();
          await target.copy(bak.path);
        } catch (_) {}
      }
      try {
        await tmp.rename(target.path);
      } catch (_) {
        // Windows rename-over-existing fallback
        if (await target.exists()) await target.delete();
        await tmp.rename(target.path);
      }
      return true;
    } catch (e) {
      debugPrint('[AtomicFileStore] writeTextAtomic($relativePath) failed: $e');
      return false;
    }
  }

  /// Reads UTF-8 text, automatically recovering from `.bak` if primary is missing or unreadable.
  Future<String?> readText(String relativePath) async {
    if (kIsWeb) return null;
    try {
      final target = await _fileFor(relativePath);
      if (await target.exists()) {
        final text = await target.readAsString();
        if (text.isNotEmpty) return text;
      }
      final bak = File('${target.path}.bak');
      if (await bak.exists()) {
        final text = await bak.readAsString();
        if (text.isNotEmpty) return text;
      }
    } catch (e) {
      debugPrint('[AtomicFileStore] readText($relativePath) failed: $e');
    }
    return null;
  }

  /// Writes JSON atomically with `.bak` fallback safety.
  Future<bool> writeJsonAtomic(String relativePath, Object value) async {
    return writeTextAtomic(relativePath, jsonEncode(value));
  }

  /// Reads & decodes JSON, automatically falling back to `.bak` if the primary file was corrupted!
  Future<dynamic> readJson(String relativePath) async {
    if (kIsWeb) return null;
    try {
      final target = await _fileFor(relativePath);
      if (await target.exists()) {
        try {
          final text = await target.readAsString();
          if (text.trim().isNotEmpty) return jsonDecode(text);
        } catch (e) {
          debugPrint('[AtomicFileStore] Primary JSON corrupted ($relativePath), trying .bak: $e');
        }
      }
      final bak = File('${target.path}.bak');
      if (await bak.exists()) {
        try {
          final text = await bak.readAsString();
          if (text.trim().isNotEmpty) {
            final recovered = jsonDecode(text);
            // Self-heal primary file from valid .bak!
            try {
              await target.writeAsString(text, flush: true);
            } catch (_) {}
            return recovered;
          }
        } catch (e) {
          debugPrint('[AtomicFileStore] Backup JSON also unreadable ($relativePath): $e');
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> deleteFile(String relativePath) async {
    if (kIsWeb) return;
    try {
      final target = await _fileFor(relativePath);
      if (await target.exists()) await target.delete();
      final bak = File('${target.path}.bak');
      if (await bak.exists()) await bak.delete();
      final tmp = File('${target.path}.tmp');
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
  }
}
