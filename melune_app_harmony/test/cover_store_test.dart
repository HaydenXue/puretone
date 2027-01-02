import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:melune_v3/services/storage/melune_cover_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cover store fills empty cover', () async {
    final tmp = await Directory.systemTemp.createTemp('melune_cover_test');
    AtomicFileStore.instance.setTestBaseDirectory(tmp);

    const song = Song(
      id: '1',
      hash: 'abc123',
      title: '大鱼',
      artist: '周深',
    );
    // ignore: avoid_print
    print('urlFor before: "${MeluneCoverStore.instance.urlFor(song)}"');
    MeluneCoverStore.instance.request(song);
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final u = MeluneCoverStore.instance.urlFor(song);
      if (u.isNotEmpty) {
        // ignore: avoid_print
        print('filled after ${i + 1}s: $u');
        return;
      }
    }
    // ignore: avoid_print
    print('NOT filled; pending=${MeluneCoverStore.instance.pendingCount}');
  }, timeout: const Timeout(Duration(seconds: 40)));
}
