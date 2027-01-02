import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:melune_v3/services/sync/dart_lan_host_server.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/services/update/ota_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Restore real loopback dart:io HttpClient (TestWidgetsFlutterBinding mocks HTTP 400 by default).
  HttpOverrides.global = null;

  group('MELUNE Connect 2.0 real HTTP pairing & v2.9.1 wire parity', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('deriveAccountConnectSecret matches MELUNE v2.9.1 byte-for-byte', () {
      expect(
        MeluneConnectService.deriveAccountConnectSecret('12345678'),
        'user-12345678:melune-connect-v1',
      );
      // Idempotent when already derived
      expect(
        MeluneConnectService.deriveAccountConnectSecret(
          'user-12345678:melune-connect-v1',
        ),
        'user-12345678:melune-connect-v1',
      );
      expect(MeluneConnectService.deriveAccountConnectSecret('   '), '');
    });

    test('POST /api/v1/auth/pair sends explicit Content-Length (strict connect.rs parity)', () async {
      // Simulate strict raw TCP server like MELUNE PC connect.rs & Android MeluneLanHostServer.kt
      // that ONLY reads body bytes declared by `Content-Length` (rejects chunked 0-length bodies!).
      final rawServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      int observedContentLength = -1;
      String observedPin = '';

      final sub = rawServer.listen((Socket client) async {
        final chunks = <int>[];
        late StreamSubscription<List<int>> sockSub;
        final done = Completer<void>();
        sockSub = client.listen((data) {
          chunks.addAll(data);
          final text = latin1.decode(chunks, allowInvalid: true);
          final headerEnd = text.indexOf('\r\n\r\n');
          if (headerEnd >= 0) {
            final headerPart = text.substring(0, headerEnd);
            final clMatch = RegExp(
              r'content-length:\s*(\d+)',
              caseSensitive: false,
            ).firstMatch(headerPart);
            final cl = int.tryParse(clMatch?.group(1) ?? '') ?? 0;
            final bodyStart = headerEnd + 4;
            if (chunks.length >= bodyStart + cl) {
              observedContentLength = cl;
              final bodyStr = utf8.decode(chunks.sublist(bodyStart, bodyStart + cl));
              if (bodyStr.isNotEmpty) {
                final m = jsonDecode(bodyStr) as Map<String, dynamic>;
                observedPin = (m['pin'] ?? '').toString();
              }
              final respBody = jsonEncode({
                'ok': observedPin == '654321',
                'token': observedPin == '654321' ? 'strict_tok_ok' : '',
                'deviceId': 'pc-strict-test',
                'deviceName': 'Strict PC',
                'platform': 'windows',
              });
              final respBytes = utf8.encode(respBody);
              client.write(
                'HTTP/1.1 ${observedPin == '654321' ? '200 OK' : '403 Forbidden'}\r\n'
                'Content-Type: application/json\r\n'
                'Content-Length: ${respBytes.length}\r\n'
                'Connection: close\r\n\r\n',
              );
              client.add(respBytes);
              if (!done.isCompleted) done.complete();
            }
          }
        });
        await done.future.timeout(const Duration(seconds: 4));
        await sockSub.cancel();
        await client.close();
      });

      try {
        final svc = MeluneConnectService.instance;
        final res = await svc.pairWithPeer(
          ip: '127.0.0.1',
          port: rawServer.port,
          pin: '654321',
        );
        expect(observedContentLength, greaterThan(10));
        expect(observedPin, '654321');
        expect(res.ok, isTrue);
        expect(svc.remoteToken, 'strict_tok_ok');
      } finally {
        await sub.cancel();
        await rawServer.close();
        await MeluneConnectService.instance.unpairRemote();
      }
    });

    test('Full loopback handshake with DartLanHostServer: PIN, Same-Account HMAC, QR & Control', () async {
      final server = DartLanHostServer.instance;
      final derivedSecret =
          MeluneConnectService.deriveAccountConnectSecret('88991122');
      final info = await server.start(
        accountSecret: derivedSecret,
        deviceName: 'Test Windows PC',
        bindPort: 0,
      );
      final port = (info['port'] as num).toInt();
      final pin = (info['pin'] ?? '').toString();
      expect(port, greaterThan(0));
      expect(pin.length, 6);

      try {
        final svc = MeluneConnectService.instance;

        // 1. Same-account zero-PIN HMAC handshake (passing raw userid, normalized automatically!)
        final autoRes = await svc.tryAutoPairWithPeer(
          ip: '127.0.0.1',
          port: port,
          accountSecret: '88991122',
        );
        expect(autoRes.ok, isTrue, reason: autoRes.message);
        expect(svc.hasPairedRemote, isTrue);

        // 2. Remote control POST reaches server
        final cmdOk = await svc.sendRemoteCommand('next');
        expect(cmdOk, isTrue);
        final events = server.pollEvents();
        expect(
          events.any(
            (e) =>
                e['type'] == 'remote-command' &&
                (e['data'] as Map)['command'] == 'next',
          ),
          isTrue,
        );

        await svc.unpairRemote();

        // 3. QR URL pairing (`http://127.0.0.1:<port>/?pin=<pin>`)
        final qrRes = await svc.pairFromQrUrl('http://127.0.0.1:$port/?pin=$pin');
        expect(qrRes.ok, isTrue, reason: qrRes.message);
        expect(svc.hasPairedRemote, isTrue);

        // 4. Public Web Remote GET / returns 200 HTML
        final httpClient = HttpClient()..findProxy = ((_) => 'DIRECT');
        try {
          final req = await httpClient.getUrl(Uri.parse('http://127.0.0.1:$port/?pin=$pin'));
          final resp = await req.close();
          final html = await utf8.decodeStream(resp);
          expect(resp.statusCode, 200);
          expect(html, contains('/api/v1/auth/pair'));
        } finally {
          httpClient.close(force: true);
        }
      } finally {
        await MeluneConnectService.instance.unpairRemote();
        await server.stop();
      }
    });
  });

  group('OTA Update Service parsing, SemVer & Edition isolation', () {
    const sampleSha =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    const sampleTvSha =
        'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';
    const sampleCarSha =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

    test('SemVer 2.0 prerelease comparison handles multi-digit betas properly', () {
      expect(OtaUpdateService.compareVersions('3.0.0-beta.10', '3.0.0-beta.7'), greaterThan(0));
      expect(OtaUpdateService.compareVersions('3.0.0', '3.0.0-beta.7'), greaterThan(0));
      expect(OtaUpdateService.compareVersions('3.0.0-beta.7', '2.9.0'), greaterThan(0));
      expect(OtaUpdateService.compareVersions('3.0.0-beta.7', '3.0.0-beta.7'), 0);
      expect(OtaUpdateService.compareVersions('desktop-v3.0.0-beta.7', '2.9.0'), greaterThan(0));
    });

    test('parseManifestPayload selects correct edition APK & applies China mirror only with valid SHA-256', () {
      final manifest = jsonEncode({
        'version': '3.0.0-beta.7',
        'tag': 'v3.0.0-beta.7',
        'channel': 'beta',
        'prerelease': true,
        'title': '弥音 · MELUNE v3.0.0-beta.7',
        'publishedAt': '2026-12-30',
        'apkFileName': 'MELUNE-v3.0.0-beta.7-arm64.apk',
        'apkSizeBytes': 28000000,
        'apkSha256': sampleSha,
        'githubDownloadUrl':
            'https://github.com/HaydenXue/puretone/releases/download/v3.0.0-beta.7/MELUNE-v3.0.0-beta.7-arm64.apk',
        'tvApkFileName': 'MELUNE-v3.0.0-beta.7-TV-Universal.apk',
        'tvApkSizeBytes': 45000000,
        'tvApkSha256': sampleTvSha,
        'tvGithubDownloadUrl':
            'https://github.com/HaydenXue/puretone/releases/download/v3.0.0-beta.7/MELUNE-v3.0.0-beta.7-TV-Universal.apk',
        'carApkFileName': 'MELUNE-v3.0.0-beta.7-Car-arm64.apk',
        'carApkSizeBytes': 28000000,
        'carApkSha256': sampleCarSha,
        'carGithubDownloadUrl':
            'https://github.com/HaydenXue/puretone/releases/download/v3.0.0-beta.7/MELUNE-v3.0.0-beta.7-Car-arm64.apk',
      });

      final mobile = OtaUpdateService.parseManifestPayload(
        manifest,
        platform: 'android',
        mirrorMode: 'auto',
      );
      expect(mobile, isNotNull);
      expect(mobile!.apkName, 'MELUNE-v3.0.0-beta.7-arm64.apk');
      expect(mobile.sha256, sampleSha);
      expect(mobile.apkDownloadUrl, startsWith('https://gh-proxy.org/https://github.com/'));

      final tv = OtaUpdateService.parseManifestPayload(
        manifest,
        platform: 'android',
        isTv: true,
        mirrorMode: 'direct',
      );
      expect(tv, isNotNull);
      expect(tv!.apkName, 'MELUNE-v3.0.0-beta.7-TV-Universal.apk');
      expect(tv.sha256, sampleTvSha);
      expect(tv.apkDownloadUrl, startsWith('https://github.com/'));

      final car = OtaUpdateService.parseManifestPayload(
        manifest,
        platform: 'android',
        isCar: true,
      );
      expect(car, isNotNull);
      expect(car!.apkName, 'MELUNE-v3.0.0-beta.7-Car-arm64.apk');
      expect(car.sha256, sampleCarSha);

      // Desktop channel must NEVER accept an Android APK payload
      final rejectedDesktop = OtaUpdateService.parseManifestPayload(
        manifest,
        platform: 'desktop',
      );
      expect(rejectedDesktop, isNull);
    });
  });
}
