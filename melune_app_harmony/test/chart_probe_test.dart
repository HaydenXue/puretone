import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/services/charts/melune_chart_service.dart';

// 临时探针：实测各平台真实榜单接口在 Dart 侧的解析结果
void main() {
  test('probe charts (netease / qq / kuwo)', () async {
    final svc = MeluneChartService.instance;
    for (final p in MeluneChartService.platforms) {
      if (p.id == 'kugou') continue;
      final charts = await svc.charts(p.id);
      // ignore: avoid_print
      print('== ${p.label} charts=${charts.length}');
      if (charts.isEmpty) continue;
      final chart = charts.first;
      final tracks = await svc.tracks(chart, platform: p.id);
      // ignore: avoid_print
      print('   ${chart.name} tracks=${tracks.length}');
      for (var i = 0; i < tracks.length && i < 3; i++) {
        final t = tracks[i];
        // ignore: avoid_print
        print(
          '   ${i + 1}. ${t.title} / ${t.artist} / ${t.durationSec}s / ${t.coverUrl}',
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
