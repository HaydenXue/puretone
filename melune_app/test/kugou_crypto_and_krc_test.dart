import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/desktop/desktop_local_scanner.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/kugou/kugou_crypto.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:melune_v3/services/palette/cover_palette_extractor.dart';
import 'package:melune_v3/services/plugins/melune_plugin_hub.dart';
import 'package:melune_v3/services/storage/atomic_file_store.dart';
import 'package:melune_v3/services/sync/dart_lan_host_server.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  group('KugouCrypto parity with v2.9.1 server/util/crypto.js & helper.js', () {
    test('calculateMid matches unsigned 128-bit MD5 decimal conversion', () {
      final mid = KugouCrypto.calculateMid('550e8400-e29b-41d4-a716-446655440000');
      expect(BigInt.tryParse(mid), isNotNull);
      expect(mid.length, greaterThanOrEqualTo(30));
    });

    test('AES random & playlist encryption roundtrip cleanly', () {
      final enc = KugouCrypto.aesEncryptRandom({'mobile': '13800138000', 'code': '123456'});
      final dec = KugouCrypto.aesDecryptHex(enc.str, enc.key);
      expect(dec, isA<Map>());
      expect((dec as Map)['mobile'], '13800138000');
      expect(dec['code'], '123456');

      final pEnc = KugouCrypto.playlistAesEncrypt({'brand': 'Xiaomi', 'device': 'marble'});
      final pDec = KugouCrypto.playlistAesDecrypt(base64Str: pEnc.str, key: pEnc.key);
      expect(pDec, isA<Map>());
      expect((pDec as Map)['device'], 'marble');
    });

    test('RSA Lite & Standard public PEM keys parse and encrypt cleanly', () {
      final pkcs1 = KugouCrypto.rsaEncryptPkcs1Hex({'aes': 'abcdef', 'uid': 0, 'token': ''});
      expect(pkcs1.length, 256); // 1024-bit RSA -> 128 bytes -> 256 hex chars
      final raw = KugouCrypto.rsaEncryptRawHex({'clienttime_ms': 1700000000000, 'key': '0123456789abcdef'});
      expect(raw.length, 256);
      final std = KugouCrypto.rsaEncryptPkcs1Hex({'aes': 'abcdef'}, isLite: false);
      expect(std.length, 256);
    });

    test('Android & Web signatures match MD5(salt + sorted + body + salt)', () {
      final sig = KugouCrypto.signatureAndroidParams(
        {'b': 2, 'a': 1},
        body: '{"x":9}',
      );
      expect(
        sig,
        KugouCrypto.md5Hex(
          '${KugouCrypto.liteSalt}a=1b=2{"x":9}${KugouCrypto.liteSalt}',
        ),
      );
      final webSig = KugouCrypto.signatureWebParams({'z': '9', 'a': '1'});
      expect(
        webSig,
        KugouCrypto.md5Hex('${KugouCrypto.webSalt}a=1z=9${KugouCrypto.webSalt}'),
      );
    });
  });

  group('KrcParser XOR + ZLib word-by-word & translation decoding', () {
    test('decodes real krc1 encrypted payload with word timings, translation & romanization', () {
      final langJson = jsonEncode({
        'content': [
          {
            'type': 1,
            'lyricContent': [
              ['When night falls'],
            ],
          },
          {
            'type': 0,
            'lyricContent': [
              ['ye', 'mu', 'di', 'chui'],
            ],
          },
        ],
      });
      final langB64 = base64Encode(utf8.encode(langJson));
      final plainKrc = '[language:$langB64]\n'
          '[1000,3200]<0,800,0>夜幕<800,1200,0>低垂<2000,1200,0>时\n';

      // Encrypt back into genuine KuGou krc1 binary wire format
      const xorKey = [64, 71, 97, 119, 94, 50, 116, 71, 81, 54, 49, 45, 206, 210, 110, 105];
      final deflated = ZLibEncoder().convert(utf8.encode(plainKrc));
      final out = <int>[0x6b, 0x72, 0x63, 0x31];
      for (var i = 0; i < deflated.length; i++) {
        out.add(deflated[i] ^ xorKey[i % xorKey.length]);
      }

      final decoded = KrcParser.decodeKrcBase64(base64Encode(out));
      final parsed = KrcParser.parseAuto(decoded);
      expect(parsed.isWordByWord, isTrue);
      expect(parsed.hasTranslation, isTrue);
      expect(parsed.hasRomanization, isTrue);
      expect(parsed.lines.length, 1);
      expect(parsed.lines.first.text, '夜幕低垂时');
      expect(parsed.lines.first.translation, 'When night falls');
      expect(parsed.lines.first.romanization, 'ye mu di chui');
      expect(parsed.lines.first.words!.length, 3);
      expect(parsed.lines.first.words![1].startMs, 1800);
      expect(KrcParser.findActiveLineIndex(parsed.lines, 1500), 0);
    });

    test('KugouApi.normalizeSong strips audio extensions and extracts multi-artist & authorId', () {
      final song = KugouApi.normalizeSong({
        'hash': 'abc123',
        'hash_320': 'def320',
        'hash_flac': 'ghiFlac',
        'filename': '王菲 - 暗涌.mp3',
        'timelen': 185000,
        'sizable_cover': 'http://imge.kugou.com/stdmusic/{size}/cover.jpg',
        'mixsongid': 987654,
        'addtime': 1700001111,
        'Singers': [
          {'name': '王菲', 'id': 3520},
          {'name': '林夕', 'id': 4111},
        ],
      });
      expect(song.artist, '王菲 / 林夕');
      expect(song.title, '暗涌');
      expect(song.authorId, '3520');
      expect(song.artists.length, 2);
      expect(song.addedAt, 1700001111);
      expect(song.durationSec, 185);
      expect(song.coverUrl, 'https://imge.kugou.com/stdmusic/480/cover.jpg');
      expect(song.hdCoverUrl, 'https://imge.kugou.com/stdmusic/720/cover.jpg');
      expect(song.bestQualityBadge, 'FLAC');
      expect(song.mixSongId, 987654);
    });
  });

  group('v3.0-beta.1 Playlist Sorting, Favorites Multi-Dim Matching & Plugin Tracks', () {
    test('stripAudioExtension cleans .mp3/.flac/.wav/.m4a suffixes cleanly', () {
      expect(KugouApi.stripAudioExtension('暗涌.mp3'), '暗涌');
      expect(KugouApi.stripAudioExtension('夜曲.FLAC'), '夜曲');
      expect(KugouApi.stripAudioExtension('Song.m4a'), 'Song');
      expect(KugouApi.stripAudioExtension('Mr. Brightside'), 'Mr. Brightside');
    });

    test('sortPlaylistSongs orders newest-first by addedAt or reversed index', () {
      final a = const Song(id: '1', hash: 'h1', title: 'B', artist: 'Z', addedAt: 100);
      final b = const Song(id: '2', hash: 'h2', title: 'A', artist: 'Y', addedAt: 300);
      final c = const Song(id: '3', hash: 'h3', title: 'C', artist: 'X', addedAt: 200);
      final newest = KugouApi.sortPlaylistSongs([a, b, c], PlaylistSortMode.newest);
      expect(newest.map((s) => s.id).toList(), ['2', '3', '1']);

      final byTitle = KugouApi.sortPlaylistSongs([a, b, c], PlaylistSortMode.title);
      expect(byTitle.map((s) => s.title).toList(), ['A', 'B', 'C']);

      // Without timestamps, newest reverses KuGou oldest-first list
      final x = const Song(id: 'x', hash: 'hx', title: 'Old', artist: 'A');
      final y = const Song(id: 'y', hash: 'hy', title: 'New', artist: 'B');
      final rev = KugouApi.sortPlaylistSongs([x, y], PlaylistSortMode.newest);
      expect(rev.map((s) => s.id).toList(), ['y', 'x']);
    });

    test('Multi-dimensional favorite matching hits across different bitrate hashes & title|artist', () {
      final app = MeluneAppState();
      final likedSong = const Song(
        id: '100',
        hash: 'aaa128',
        hash320: 'bbb320',
        hashFlac: 'cccflac',
        mixSongId: 555666,
        title: '暗涌',
        artist: '王菲',
      );
      app.syncFavoritesFromFullList([likedSong]);

      // Match via different primary hash that equals hashFlac
      expect(
        app.isFavorite(const Song(id: '200', hash: 'CCCFLAC', title: 'Other', artist: 'Other')),
        isTrue,
      );
      // Match via mixSongId
      expect(
        app.isFavorite(const Song(id: '300', hash: 'zzz', mixSongId: 555666, title: 'X', artist: 'Y')),
        isTrue,
      );
      // Match via normalized title + artist when search returns different audio hash
      expect(
        app.isFavorite(const Song(id: '400', hash: 'diffhash', title: '暗涌', artist: '王菲')),
        isTrue,
      );
      expect(
        app.isFavorite(const Song(id: '500', hash: 'other', title: '红豆', artist: '王菲')),
        isFalse,
      );
    });

    test('KugouApi.fromPluginTrack preserves plugin streamUrl, headers, sourcePluginId & extra', () {
      final s = KugouApi.fromPluginTrack(
        {
          'id': 'radio_1',
          'title': 'Midnight Jazz FM.mp3',
          'artist': 'Tokyo Radio',
          'streamUrl': 'https://stream.example.com/live.aac',
          'headers': {'Referer': 'https://example.com'},
          'isLive': true,
          'sourcePlatform': 'radio',
          'extra': {'stationUuid': 'u-99'},
        },
        defaultPluginId: 'melune-radio',
      );
      expect(s.title, 'Midnight Jazz FM');
      expect(s.sourcePluginId, 'melune-radio');
      expect(s.resolvedUrl, 'https://stream.example.com/live.aac');
      expect(s.streamHeaders?['Referer'], 'https://example.com');
      expect(s.isLiveStream, isTrue);
      expect(s.extra?['stationUuid'], 'u-99');
    });
  });

  group('v3.0-beta.2 Zero-Stutter Bus, SWR Cache, AMLL Purification & Color Clamp', () {
    test('KrcParser.purifyAmll removes credit lines while keeping KRC word timings', () {
      const krc = '''
[0,1500]<0,500,0>作词：<500,1000,0>林夕
[1600,1500]<0,500,0>作曲：<500,1000,0>陈辉阳
[3200,2000]<0,600,0>害怕<600,700,0>悲剧<1300,700,0>重演
[5500,2000]<0,800,0>我的<800,1200,0>命中命中
[7800,2000]<0,800,0>越美丽<800,1200,0>的东西
[10000,2000]<0,800,0>我越不可<800,1200,0>碰
[12200,2000]<0,800,0>其实我<800,1200,0>再去爱惜你
''';
      final parsed = KrcParser.parseKrcText(krc);
      final clean = KrcParser.purifyAmll(parsed);
      expect(clean.isWordByWord, isTrue);
      expect(clean.lines.first.text, '害怕悲剧重演');
      expect(clean.lines.first.words?.length, 3);
      expect(clean.sourceLabel, contains('AMLL'));
    });

    test('CoverPaletteExtractor.clampAccentForUi eliminates muddy olive/yellow washes', () {
      const muddyYellow = Color(0xFFB5B04A);
      final clampedDark = CoverPaletteExtractor.clampAccentForUi(muddyYellow, ui.Brightness.dark);
      final hsl = HSLColor.fromColor(clampedDark);
      expect(hsl.saturation, greaterThanOrEqualTo(0.55));
      expect(hsl.hue < 46 || hsl.hue > 78, isTrue);
    });

    test('MeluneAppState SWR playlist cache hydrates instantly and stays fresh within TTL', () {
      final app = MeluneAppState();
      final songs = [
        const Song(id: 's1', hash: 'h1', title: '暗涌', artist: '王菲'),
        const Song(id: 's2', hash: 'h2', title: '红豆', artist: '王菲'),
      ];
      app.syncFavoritesFromFullList(songs, total: 2);
      expect(app.isPlaylistCacheFresh(MeluneAppState.favoriteCacheKey), isTrue);
      expect(app.getCachedPlaylistTracks(MeluneAppState.favoriteCacheKey).length, 2);
    });
  });

  group('v3.0-beta.6 Built-In Plugin Purification & MELUNE Connect QR Parsing', () {
    test('MelunePluginHub.isBuiltInV3Plugin blocks 7 core-integrated plugins and keeps melune-song-download external', () {
      for (final builtIn in const [
        'melune-local-music',
        'melune-playlist-import',
        'melune-connect',
        'melune-listen-together',
        'melune-motion-cover',
        'melune-audio-match',
      ]) {
        expect(MelunePluginHub.isBuiltInV3Plugin(builtIn), isTrue, reason: builtIn);
      }
      // Lyric cleaner restored to official store in beta.8; Download remains external plugin-only
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-lyric-cleaner'), isFalse);
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-song-download'), isFalse);
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-lx-source-adapter'), isFalse);
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-media-server'), isFalse);
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-radio-ambience'), isFalse);
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-daily-vip'), isFalse);
    });

    test('MeluneConnectService.parseQrPairingPayload decodes URI and pasted IP/PIN strings', () {
      final fromUri = MeluneConnectService.parseQrPairingPayload(
        'melune://connect?ip=192.168.1.42&port=29731&pin=839201&name=Desktop',
      );
      expect(fromUri, isNotNull);
      expect(fromUri!.ip, '192.168.1.42');
      expect(fromUri.port, 29731);
      expect(fromUri.pin, '839201');

      final fromText = MeluneConnectService.parseQrPairingPayload(
        '10.0.0.18:43828 PIN:654321',
      );
      expect(fromText, isNotNull);
      expect(fromText!.ip, '10.0.0.18');
      expect(fromText.port, 43828);
      expect(fromText.pin, '654321');

      expect(MeluneConnectService.parseQrPairingPayload('invalid-qr'), isNull);
    });
  });

  group('v3.0-beta.4 Favorites Exact Count, Universal QR & DartLanHostServer Loopback', () {
    test('parseQrPairingPayload parses PC http://ip:port/?pin= and no-PIN URLs cleanly', () {
      final pcQr = MeluneConnectService.parseQrPairingPayload(
        'http://192.168.1.88:43828/?pin=299028',
      );
      expect(pcQr, isNotNull);
      expect(pcQr!.ip, '192.168.1.88');
      expect(pcQr.port, 43828);
      expect(pcQr.pin, '299028');

      final noPin = MeluneConnectService.parseQrPairingPayload(
        'http://192.168.1.88:43828/',
      );
      expect(noPin, isNotNull);
      expect(noPin!.ip, '192.168.1.88');
      expect(noPin.port, 43828);
      expect(noPin.pin, isEmpty);
    });

    test('MeluneAppState.favoriteSongCount returns true song count instead of multi-bitrate hash sum', () {
      final app = MeluneAppState();
      final songs = [
        const Song(
          id: 's1',
          hash: 'h1_128',
          hash320: 'h1_320',
          hashFlac: 'h1_flac',
          title: '暗涌',
          artist: '王菲',
        ),
        const Song(
          id: 's2',
          hash: 'h2_128',
          hash320: 'h2_320',
          hashFlac: 'h2_flac',
          title: '红豆',
          artist: '王菲',
        ),
      ];
      app.syncFavoritesFromFullList(songs, total: 1496);
      // favoriteHashes has 6 hashes across 2 songs, while true total is 1496!
      expect(app.favoriteHashes.length, 6);
      expect(app.favoriteSongCount, 1496);
    });

    test('DartLanHostServer supports real loopback challenge + HMAC zero-PIN auto-auth + PIN pair + status + control', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final server = DartLanHostServer.instance;
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      try {
        final info = await server.start(
          accountSecret: 'uid-melune-9988',
          deviceName: 'Test-Desktop',
          bindPort: 0,
        );
        expect(info['running'], isTrue);
        final port = info['port'] as int;
        final pin = info['pin'] as String;
        expect(port, greaterThan(0));
        expect(pin.length, 6);

        server.updateSnapshot({
          'title': '一场游戏一场梦',
          'artist': '音乐磁场',
          'isPlaying': true,
          'positionMs': 42000,
          'durationMs': 246000,
        });

        // 1. Challenge -> HMAC-SHA256 Zero-PIN Auto-Pair
        final chReq = await client.getUrl(Uri.parse('http://127.0.0.1:$port/api/v1/challenge'));
        final chRes = await chReq.close();
        expect(chRes.statusCode, 200);
        final chJson = jsonDecode(await utf8.decodeStream(chRes)) as Map<String, dynamic>;
        final nonce = chJson['nonce'] as String;
        const cid = 'phone-loopback-1';
        final proof = MeluneConnectService.computeAutoAuthProof(
          'uid-melune-9988',
          nonce,
          cid,
        );

        final autoReq = await client.postUrl(Uri.parse('http://127.0.0.1:$port/api/v1/auth/auto'));
        autoReq.headers.contentType = ContentType.json;
        autoReq.write(jsonEncode({
          'nonce': nonce,
          'proof': proof,
          'clientDeviceId': cid,
          'clientDeviceName': 'Test Phone',
        }));
        final autoRes = await autoReq.close();
        expect(autoRes.statusCode, 200);
        final autoJson = jsonDecode(await utf8.decodeStream(autoRes)) as Map<String, dynamic>;
        final autoToken = (autoJson['token'] ?? '') as String;
        expect(autoToken.length, greaterThanOrEqualTo(32));

        // 2. PIN Pair
        final pairReq = await client.postUrl(Uri.parse('http://127.0.0.1:$port/api/v1/auth/pair'));
        pairReq.headers.contentType = ContentType.json;
        pairReq.write(jsonEncode({
          'pin': pin,
          'clientDeviceId': 'phone-pin-2',
          'clientDeviceName': 'Test PIN Phone',
        }));
        final pairRes = await pairReq.close();
        expect(pairRes.statusCode, 200);
        final pairJson = jsonDecode(await utf8.decodeStream(pairRes)) as Map<String, dynamic>;
        final pinToken = (pairJson['token'] ?? '') as String;
        expect(pinToken.length, greaterThanOrEqualTo(32));

        // 3. Authenticated Status + Control Command Roundtrip
        final stReq = await client.getUrl(Uri.parse('http://127.0.0.1:$port/api/v1/status'));
        stReq.headers.set('Authorization', 'Bearer $autoToken');
        final stRes = await stReq.close();
        expect(stRes.statusCode, 200);
        final stJson = jsonDecode(await utf8.decodeStream(stRes)) as Map<String, dynamic>;
        expect((stJson['playback'] as Map)['title'], '一场游戏一场梦');

        final ctlReq = await client.postUrl(Uri.parse('http://127.0.0.1:$port/api/v1/control'));
        ctlReq.headers.set('Authorization', 'Bearer $pinToken');
        ctlReq.headers.contentType = ContentType.json;
        ctlReq.write(jsonEncode({'command': 'next'}));
        final ctlRes = await ctlReq.close();
        expect(ctlRes.statusCode, 200);

        final events = server.pollEvents();
        expect(events.any((e) => e['type'] == 'peer-connected'), isTrue);
        final cmd = events.where((e) => e['type'] == 'remote-command').last;
        expect((cmd['data'] as Map)['command'], 'next');

        // 4. Queue Insert-Next route parity
        final insReq = await client.postUrl(Uri.parse('http://127.0.0.1:$port/api/v1/queue/insert-next'));
        insReq.headers.set('Authorization', 'Bearer $autoToken');
        insReq.headers.contentType = ContentType.json;
        insReq.write(jsonEncode({
          'song': {
            'id': 'kg_next_1',
            'hash': 'abcdef123456',
            'title': '富士山下',
            'artist': '陈奕迅',
            'cover': 'https://example.com/eason.jpg',
            'duration': 259,
            'album_id': '9901',
            'mixsongid': 880012,
          },
        }));
        final insRes = await insReq.close();
        expect(insRes.statusCode, 200);
        final insEvents = server.pollEvents();
        expect(insEvents.any((e) => e['type'] == 'queue-insert-next'), isTrue);
      } finally {
        client.close(force: true);
        await server.stop();
        HttpOverrides.global = prevOverrides;
      }
    });
  });

  group('v3.0-beta.6 Atomic Storage, Song FX, Connect Dual-Compat & Desktop Scanner', () {
    test('AtomicFileStore persists JSON atomically and self-heals from .bak when primary is corrupted', () async {
      final tmp = await Directory.systemTemp.createTemp('melune_atomic_test_');
      AtomicFileStore.instance.setTestBaseDirectory(tmp);
      try {
        await AtomicFileStore.instance.writeJsonAtomic('plugins/index.json', {
          'version': 1,
          'plugins': [
            {'id': 'melune-daily-vip', 'enabled': true},
          ],
        });
        await AtomicFileStore.instance.writeJsonAtomic('plugins/index.json', {
          'version': 2,
          'plugins': [
            {'id': 'melune-daily-vip', 'enabled': true},
            {'id': 'melune-song-download', 'enabled': true},
          ],
        });

        final normal = await AtomicFileStore.instance.readJson('plugins/index.json');
        expect((normal as Map)['version'], 2);

        // Corrupt primary file to simulate mid-write power loss / crash
        final primary = File('${tmp.path}${Platform.pathSeparator}plugins${Platform.pathSeparator}index.json');
        await primary.writeAsString('{broken_json');

        // AtomicFileStore must recover cleanly from `.bak`!
        final recovered = await AtomicFileStore.instance.readJson('plugins/index.json');
        expect(recovered, isA<Map>());
        expect((recovered as Map)['version'], 1);
      } finally {
        AtomicFileStore.instance.setTestBaseDirectory(null);
        await tmp.delete(recursive: true);
      }
    });

    test('MeluneConnectService decodes v2.9.1 PC song keys and handles queue-insert-next', () {
      final decoded = MeluneConnectService.decodeCompatSong({
        'hash': 'abc123',
        'title': '暗涌',
        'artist': '王菲',
        'cover': 'https://img.example/cover.jpg',
        'duration': 260,
        'album_id': '10086',
        'mixsongid': 556677,
      });
      expect(decoded.coverUrl, 'https://img.example/cover.jpg');
      expect(decoded.durationSec, 260);
      expect(decoded.albumId, '10086');
      expect(decoded.mixSongId, 556677);

      final dual = MeluneConnectService.encodeDualCompatSong(decoded);
      expect(dual['cover'], 'https://img.example/cover.jpg');
      expect(dual['coverUrl'], 'https://img.example/cover.jpg');
      expect(dual['album_id'], '10086');
      expect(dual['mixsongid'], 556677);

      final app = MeluneAppState();
      app.queue = [const Song(id: 's0', hash: 'h0', title: '曲0', artist: 'A')];
      app.currentIndex = 0;
      MeluneConnectService.instance.handleHostIncomingEventForTest(app, {
        'type': 'queue-insert-next',
        'data': {
          'fromDeviceName': 'Windows PC',
          'payload': {'song': dual},
        },
      });
      expect(app.queue.length, 2);
      expect(app.queue[1].title, '暗涌');
    });

    test('kSongEffectOptions matches KuGou magic_* 1:1 IDs and DesktopLocalScanner filters lossless audio', () {
      final ids = kSongEffectOptions.map((o) => o.id).toList();
      expect(ids, ['off', 'piano', 'vocal', 'accompany', 'subwoofer', 'ancient', 'surnay', 'dj']);

      expect(DesktopLocalScanner.isSupportedAudioPath('/music/Eason - K歌之王.flac'), isTrue);
      expect(DesktopLocalScanner.isSupportedAudioPath(r'C:\Music\Album\01.dsf'), isTrue);
      expect(DesktopLocalScanner.isSupportedAudioPath('/music/cover.jpg'), isFalse);

      final parsed = DesktopLocalScanner.parseFilenameMeta('陈奕迅 - 富士山下.flac');
      expect(parsed.artist, '陈奕迅');
      expect(parsed.title, '富士山下');
    });
  });

  group('v3.0-beta.8 Regression: ELRC Word Lyrics, Artist JSON Bio, AudioMatch Binary Sign & AutoEQ Host Bridge', () {
    test('KrcParser.parseLrcText parses ELRC inline word timestamps as ONE line (Fixes #139 duplicate lines)', () {
      const elrc = '''
[00:12.00]可[00:12.30]能[00:12.60] 在[00:13.00]爱[00:13.40]里[00:13.80]面[00:14.20]这[00:14.60]样[00:15.00]算[00:15.40]笨[00:15.90]
[00:16.50]<00:16.80>可<00:17.10>能 <00:17.50>永<00:17.90>远<00:18.30>没<00:18.70>有<00:19.10>所<00:19.50>谓<00:19.90>永<00:20.30>恒
''';
      final parsed = KrcParser.parseLrcText(elrc);
      expect(parsed.lines.length, 2);
      expect(parsed.isWordByWord, isTrue);
      expect(parsed.lines[0].text, '可能 在爱里面这样算笨');
      expect(parsed.lines[0].words, isNotNull);
      expect(parsed.lines[0].words!.length, 10);
      expect(parsed.lines[0].endMs, 15900);
      expect(parsed.lines[1].text, '可能 永远没有所谓永恒');
      expect(parsed.lines[1].words!.length, 10);
    });

    test('KrcParser.parseLrcText still supports compressed multi-timestamp leading LRC lines', () {
      const compressed = '[00:10.00][01:20.50]重复的副歌歌词';
      final parsed = KrcParser.parseLrcText(compressed);
      expect(parsed.lines.length, 2);
      expect(parsed.isWordByWord, isFalse);
      expect(parsed.lines[0].startMs, 10000);
      expect(parsed.lines[1].startMs, 80500);
      expect(parsed.lines[0].text, '重复的副歌歌词');
    });

    test('KugouApi.parseArtistIntro cleanly extracts structured List/JSON without [{content: leak', () {
      final listIntro = [
        {'title': '基本资料', 'content': '王菲（Faye Wong），1969年8月8日出生于北京。'},
        {'title': '代表作品', 'content': '红豆、暗涌、匆匆那年'},
      ];
      final res1 = KugouApi.parseArtistIntro(listIntro, '');
      expect(res1, contains('王菲（Faye Wong）'));
      expect(res1, contains('代表作品\n红豆、暗涌、匆匆那年'));
      expect(res1.contains('[{content:'), isFalse);

      const dartMapStr = '[{content: 王菲（Faye Wong），中国流行乐女歌手。}]';
      final res2 = KugouApi.parseArtistIntro(dartMapStr, '');
      expect(res2, '王菲（Faye Wong），中国流行乐女歌手。');

      const jsonStr = '[{"title":"简介","content":"华语殿堂级歌手"}]';
      final res3 = KugouApi.parseArtistIntro(jsonStr, '');
      expect(res3, contains('华语殿堂级歌手'));
      expect(res3.contains('[{'), isFalse);
    });

    test('KugouCrypto.signatureAndroidParams incorporates binary PCM bodyBytes into MD5', () {
      final params = {'appid': 3116, 'clienttime': 1700000000, 'mid': '12345'};
      final sigNoBody = KugouCrypto.signatureAndroidParams(params, isLite: true);
      final pcm = Uint8List.fromList([0x01, 0x02, 0x7F, 0x80, 0xFF, 0x10]);
      final sigWithBody = KugouCrypto.signatureAndroidParams(
        params,
        bodyBytes: pcm,
        isLite: true,
      );
      expect(sigWithBody.length, 32);
      expect(sigWithBody, isNot(sigNoBody));
    });

    test('MelunePluginHub removes melune-lyric-cleaner from built-in mask & wires audio EQ callbacks', () async {
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-lyric-cleaner'), isFalse);
      expect(MelunePluginHub.isBuiltInV3Plugin('melune-local-music'), isTrue);

      final app = MeluneAppState();
      final bands = [2.5, 1.5, 0.5, -1.0, 0.0, 1.2, 2.0, 1.5, 0.8, 0.0];
      final res = await app.pluginHub.onSetEqBands!(bands, 'autoeq:sennheiser-hd-600');
      expect(res['ok'], isTrue);
      expect(app.eqPresetId, 'autoeq:sennheiser-hd-600');
      expect(app.eqBands.first, 2.5);

      final reset = await app.pluginHub.onResetEq!();
      expect(reset['ok'], isTrue);
      expect(app.eqPresetId, 'flat');
      expect(app.eqBands.every((v) => v == 0.0), isTrue);
    });
  });
}
