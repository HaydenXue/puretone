import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';

/// 封面兜底补齐。有两个来源天生没有封面：
///
/// - 酷狗 `rank/audio`、`everyday_song_recommend` 这类列表接口，很多条目只回
///   hash / 歌名 / 歌手，压根不带封面字段；
/// - 本地无损文件本来就没内嵌图，扫描器只能给空串。
///
/// 这里统一兜底：覆盖表（按 hash / 歌名|歌手 / 本地 uri 建键）→ 都没有就去酷狗
/// 搜同名歌曲挑一张对得上标题+歌手的封面。本地曲目额外把图下到沙箱 `covers/`
/// 里，键到文件路径落盘，冷启动/重新扫描后也还在，等于永久保存。
class MeluneCoverStore extends ChangeNotifier {
  MeluneCoverStore._();

  static final MeluneCoverStore instance = MeluneCoverStore._();

  static const String _indexPath = 'cache/cover_overrides.json';
  static const int _maxConcurrent = 2;

  /// 每次会话最多自动补多少首。补封面要搜酷狗，无限补会把图片带宽、并发连接
  /// 全吃掉，反而让本来就有的封面加载失败（r54 就踩了这个：整页图全变占位）。
  int _budget = 90;

  /// 键 -> 封面地址（远程 https 或本地封面文件绝对路径）
  final Map<String, String> _index = <String, String>{};
  final Set<String> _pending = <String>{};
  final Set<String> _failed = <String>{};
  final List<Song> _queue = <Song>[];

  bool _loaded = false;
  int _active = 0;
  Future<void>? _loading;

  /// 诊断用：把内部计数吐出来，界面全占位时能立刻分清是预算用完、还在排队，
  /// 还是请求根本没进来。
  String debugStats() =>
      'budget=$_budget index=${_index.length} pending=${_pending.length} '
      'failed=${_failed.length} active=$_active queue=${_queue.length} loaded=$_loaded '
      'calls=$debugCalls noCover=$debugBlockedHasCover budgetCut=$debugBlockedBudget '
      'seen=$debugBlockedSeen noKey=$debugBlockedNoKey';

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final raw = await AtomicFileStore.instance.readJson(_indexPath);
        if (raw is Map && raw['items'] is Map) {
          (raw['items'] as Map).forEach((k, v) {
            final key = k.toString();
            final value = v?.toString() ?? '';
            if (key.isNotEmpty && value.isNotEmpty) _index[key] = value;
          });
        }
      } catch (_) {}
      _loaded = true;
      debugPrint('[MELUNE v3] cover index loaded ${_index.length}');
    }();
  }

  Future<void> _persist() async {
    try {
      await AtomicFileStore.instance.writeJsonAtomic(_indexPath, <String, dynamic>{
        'version': 1,
        'items': _index,
      });
    } catch (_) {}
  }

  static String _norm(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(RegExp(r'''[-_·・,，.。()\[\]（）【】!！?？"“”]'''), '');

  /// hash 优先（列表条目通常有 hash），否则退回「歌名+歌手」，最后用本地 uri。
  String _key(Song song) {
    final hash = song.hash.trim().toLowerCase();
    if (hash.isNotEmpty && !hash.startsWith('ext_') && !hash.startsWith('local_')) {
      return 'h:$hash';
    }
    final title = _norm(song.title);
    final artist = _norm(song.artist);
    if (title.isNotEmpty) return 'n:$title|$artist';
    return '';
  }

  bool _localFileAlive(String path) {
    if (path.isEmpty) return false;
    if (!path.startsWith('file://') && !path.startsWith('/')) return false;
    try {
      final p = path.startsWith('file://') ? Uri.parse(path).toFilePath() : path;
      return File(p).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// 同步取封面地址：曲目自带优先，其次覆盖表。没有就返回空串。
  String urlFor(Song song) {
    var own = song.coverUrl.trim();
    if (own.startsWith('//')) own = 'https:$own';
    if (own.isNotEmpty) {
      if (own.startsWith('file://') || own.startsWith('/')) {
        // 自带的是本地路径但文件已不在（换机/删图），当成没有，走联网兜底。
        if (_localFileAlive(own)) return own;
      } else if (own.startsWith('http://')) {
        // 明文 http 在鸿蒙上直接被拒（网易云 picUrl、QQ frontPicUrl 都是 http），
        // 统一升到 https，别让它变成空封面。
        // 酷我 kwcdn 域名没开 https，但同路径在 img*.kuwo.cn 上可用，先换域名。
        var s = own.substring(7);
        if (s.contains('kwcdn.kuwo.cn')) {
          s = s.replaceAll('.kwcdn.kuwo.cn', '.kuwo.cn');
        }
        return 'https://$s';
      } else if (own.startsWith('http')) {
        return own;
      } else if (own.contains('.') && own.contains('/')) {
        // 裸域名地址（imge.kugou.com/...）补上协议再用
        return 'https://$own';
      }
      // 其它没法用的脏值：当成没有封面，交给下面的兜底
    }
    final uri = (song.localUri ?? '').trim();
    if (uri.isNotEmpty) {
      final local = _index['l:$uri'];
      if (local != null && _localFileAlive(local)) return local;
    }
    final key = _key(song);
    if (key.isEmpty) return '';
    final remote = _index[key];
    return remote ?? '';
  }

  /// 界面上发现没封面就调这个，内部去重 + 限流，可以每帧调。
  void request(Song song) {
    debugCalls++;
    if (song.title.trim().isEmpty) {
      debugEmptyTitle++;
      return;
    }
    if (_budget <= 0) {
      debugBlockedBudget++;
      return;
    }
    if (urlFor(song).isNotEmpty) {
      debugBlockedHasCover++;
      return;
    }
    final uri = (song.localUri ?? '').trim();
    final key = uri.isNotEmpty ? 'l:$uri' : _key(song);
    if (key.isEmpty) {
      debugBlockedNoKey++;
      return;
    }
    if (_index[key] != null || _pending.contains(key) || _failed.contains(key)) {
      debugBlockedSeen++;
      return;
    }
    _pending.add(key);
    _queue.add(song);
    _pump();
  }

  int debugCalls = 0;
  int debugBlockedBudget = 0;
  int debugBlockedHasCover = 0;
  int debugBlockedNoKey = 0;
  int debugBlockedSeen = 0;
  int debugEmptyTitle = 0;

  /// 用户手动「刷新」时把失败过的再试一遍。
  void resetFailures() {
    if (_failed.isEmpty) return;
    _failed.clear();
    notifyListeners();
  }

  void _pump() {
    while (_active < _maxConcurrent && _queue.isNotEmpty) {
      final song = _queue.removeAt(0);
      _active++;
      unawaited(
        _work(song).whenComplete(() {
          _active--;
          _pump();
        }),
      );
    }
  }

  Future<void> _work(Song song) async {
    await _ensureLoaded();
    final uri = (song.localUri ?? '').trim();
    final key = uri.isNotEmpty ? 'l:$uri' : _key(song);
    if (key.isEmpty) return;
    if (_budget <= 0) {
      _pending.remove(key);
      return;
    }
    _budget--;
    try {
      // 给图片加载让路：补封面是"锦上添花"，别把带宽抢光。
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final coverUrl = await KugouApi.instance.findCoverBySearch(song.title, song.artist);
      debugPrint('[MELUNE v3] cover search "${song.title}" -> "${coverUrl.isEmpty ? '-' : coverUrl}"');
      if (coverUrl.isEmpty) {
        _failed.add(key);
        _pending.remove(key);
        return;
      }
      if (uri.isNotEmpty) {
        final saved = await _downloadLocalCover(uri, key, coverUrl);
        if (saved != null) {
          _index['l:$uri'] = saved;
          _pending.remove(key);
          await _persist();
          notifyListeners();
          return;
        }
      }
      _index[key] = coverUrl;
      _pending.remove(key);
      await _persist();
      notifyListeners();
    } catch (_) {
      _failed.add(key);
      _pending.remove(key);
    }
  }

  /// 把远程封面落到沙箱 `covers/<sha1(uri)>.img`，返回绝对路径。
  Future<String?> _downloadLocalCover(String uri, String key, String coverUrl) async {
    try {
      final base = await AtomicFileStore.instance.getBaseDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}covers');
      if (!await dir.exists()) await dir.create(recursive: true);
      final digest = sha1.convert(utf8.encode(uri)).toString();
      final target = File('${dir.path}${Platform.pathSeparator}$digest.img');
      if (await target.exists() && await target.length() > 512) return target.path;

      final tmp = File('${target.path}.part');
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..userAgent = 'Mozilla/5.0 (HarmonyOS) MELUNE/3.0';
      try {
        final req = await client.getUrl(Uri.parse(coverUrl));
        req.headers.set(HttpHeaders.acceptHeader, 'image/*,*/*');
        final res = await req.close();
        if (res.statusCode < 200 || res.statusCode >= 300) return null;
        final sink = tmp.openWrite();
        await sink.addStream(res);
        await sink.close();
        if (!await tmp.exists() || await tmp.length() < 512) {
          if (await tmp.exists()) await tmp.delete();
          return null;
        }
        final done = await tmp.rename(target.path);
        return done.path;
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      debugPrint('[MELUNE v3] local cover failed: $key -> $e');
      return null;
    }
  }

  /// 本地曲库扫完/恢复后调一把，把没封面的曲目排进队列。
  void warmLocal(List<Song> songs) {
    for (final s in songs) {
      if ((s.localUri ?? '').isEmpty) continue;
      request(s);
    }
  }

  /// 设置页「立即补齐」：清掉失败记录，把传进来的歌重新排一遍。
  /// 返回这次排进队列的条数，给 UI 做提示文案。
  int retryAll(Iterable<Song> songs) {
    _failed.clear();
    _budget = 90;
    var queued = 0;
    final before = _pending.length;
    for (final s in songs) {
      request(s);
    }
    queued = _pending.length - before;
    notifyListeners();
    return queued;
  }

  /// 设置页「清空封面缓存」：删沙箱 `covers/` 目录 + 清覆盖表。
  /// 曲目自带的远程封面不受影响，只是把兜底补过的都丢掉重来。
  Future<void> clearAll() async {
    _queue.clear();
    _pending.clear();
    _failed.clear();
    _index.clear();
    try {
      final base = await AtomicFileStore.instance.getBaseDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}covers');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('[MELUNE v3] cover cache clear dir failed: $e');
    }
    try {
      await AtomicFileStore.instance.writeJsonAtomic(_indexPath, <String, dynamic>{
        'version': 1,
        'items': <String, String>{},
      });
    } catch (e) {
      debugPrint('[MELUNE v3] cover cache clear index failed: $e');
    }
    notifyListeners();
  }

  int get pendingCount => _pending.length;

  /// 覆盖表里已有的条数（含本地落盘封面），设置页可以显示。
  int get cachedCount => _index.length;
}
