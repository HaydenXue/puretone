import 'dart:convert';

import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 榜单平台描述。
///
/// 鸿蒙移植版只保留官方酷狗榜单（数据全部来自酷狗官方开放接口），
/// 不内置任何第三方平台的抓取实现。
class ChartPlatform {
  const ChartPlatform(this.id, this.label);

  final String id;
  final String label;
}

/// 榜单服务：仅对接酷狗官方 `/ocean/v6/rank/list` 与 `/openapi/kmr/v2/rank/audio`。
///
/// 本地只做两层缓存（内存 + prefs），用于首帧先出封面与预览曲，再打网络刷新。
class MeluneChartService {
  MeluneChartService._();

  static final MeluneChartService instance = MeluneChartService._();

  static const List<ChartPlatform> platforms = <ChartPlatform>[
    ChartPlatform('kugou', '酷狗'),
  ];

  static final Map<String, List<RankChartSummary>> _mem =
      <String, List<RankChartSummary>>{};

  static const String _cachePrefix = 'v3.charts.';

  /// 读取上次落盘的榜单（首帧用），没有则返回空。
  Future<List<RankChartSummary>> cachedCharts(String platform) async {
    final key = _key(platform);
    final hit = _mem[key];
    if (hit != null && hit.isNotEmpty) return hit;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_cachePrefix$key');
      if (raw == null || raw.isEmpty) return const <RankChartSummary>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <RankChartSummary>[];
      final out = <RankChartSummary>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = (item['rankId'] as num?)?.toInt() ?? 0;
        final name = (item['name'] ?? '').toString();
        if (id == 0 || name.isEmpty) continue;
        final previews = <String>[];
        final pv = item['previewSongs'];
        if (pv is List) {
          for (final s in pv) {
            previews.add(s.toString());
          }
        }
        out.add(
          RankChartSummary(
            rankId: id,
            name: name,
            intro: (item['intro'] ?? '').toString(),
            updateFrequency: (item['updateFrequency'] ?? '').toString(),
            coverUrl: (item['coverUrl'] ?? '').toString(),
            zone: (item['zone'] ?? '热门榜').toString(),
            previewSongs: previews,
            platform: 'kugou',
          ),
        );
      }
      if (out.isEmpty) return const <RankChartSummary>[];
      _mem[key] = out;
      return out;
    } catch (_) {
      return const <RankChartSummary>[];
    }
  }

  /// 拉取榜单列表：只走酷狗官方接口，成功即落盘。
  Future<List<RankChartSummary>> charts(String platform) async {
    final key = _key(platform);
    try {
      final list = await KugouApi.instance.getRankList();
      if (list.isEmpty) return cachedCharts(platform);
      _mem[key] = list;
      await _persist(key, list);
      return list;
    } catch (_) {
      return cachedCharts(platform);
    }
  }

  /// 拉取某个榜单的歌曲（分页）。
  Future<List<Song>> tracks(
    RankChartSummary chart, {
    String platform = 'kugou',
    int page = 1,
    int pageSize = 50,
  }) async {
    try {
      return await KugouApi.instance.getRankSongs(
        chart.rankId,
        page: page,
        pageSize: pageSize,
      );
    } catch (_) {
      return const <Song>[];
    }
  }

  String _key(String platform) => platform.trim().isEmpty ? 'kugou' : platform.trim();

  Future<void> _persist(String key, List<RankChartSummary> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = list
          .map(
            (c) => <String, dynamic>{
              'rankId': c.rankId,
              'name': c.name,
              'intro': c.intro,
              'updateFrequency': c.updateFrequency,
              'coverUrl': c.coverUrl,
              'zone': c.zone,
              'previewSongs': c.previewSongs,
            },
          )
          .toList();
      await prefs.setString('$_cachePrefix$key', jsonEncode(payload));
    } catch (_) {}
  }
}
