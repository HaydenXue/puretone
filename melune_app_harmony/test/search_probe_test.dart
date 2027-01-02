import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dump search raw body', () async {
    final tmp = await Directory.systemTemp.createTemp('melune_probe');
    AtomicFileStore.instance.setTestBaseDirectory(tmp);

    final api = KugouApi.instance;
    final body = await api.debugRawBody(
      path: '/v2/search/song',
      method: 'GET',
      params: {
        'keyword': '大鱼 周深',
        'page': 1,
        'pagesize': 5,
        'platform': 'AndroidFilter',
        'iscorrection': 1,
        'privilegefilter': 0,
        'area_code': 1,
        'dopicfull': 1,
        'clientver': 201,
      },
    );
    final s = jsonEncode(body);
    // ignore: avoid_print
    print('RAW LEN=${s.length}');
    // ignore: avoid_print
    print(s.length > 2500 ? s.substring(0, 2500) : s);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
