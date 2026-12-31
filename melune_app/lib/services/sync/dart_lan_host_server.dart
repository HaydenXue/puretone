import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:shared_preferences/shared_preferences.dart';

/// Pure-Dart Symmetric MELUNE Connect 2.0 LAN Host Server for Windows / macOS / Linux / iOS.
/// Implements exact byte-for-byte wire parity with MELUNE PC `connect.rs` & Android `MeluneLanHostServer.kt`:
/// - HTTP/1.1 on TCP `43828` (fallback ephemeral port)
/// - UDP `43827` discovery beacon broadcast & passive peer scanning
/// - `/api/v1/challenge` + `/api/v1/auth/auto` (HMAC-SHA256 zero-PIN same-account handshake)
/// - `/api/v1/auth/pair` (6-digit PIN) & `/api/v1/auth/disconnect`
/// - `/api/v1/status`, `/api/v1/control`, `/api/v1/handoff/push|pull`
/// - `/api/v1/library/local`, `/api/v1/stream/local` (with HTTP `Range` lossless seeking!)
/// - Built-in `/` HTML Web Remote for phone browsers
class DartLanHostServer {
  DartLanHostServer._();
  static final DartLanHostServer instance = DartLanHostServer._();

  static const int defaultHttpPort = 43828;
  static const int discoveryUdpPort = 43827;
  static const _prefsDeviceIdKey = 'v3.dartConnect.deviceId';
  static const _prefsDeviceNameKey = 'v3.dartConnect.deviceName';
  static const _prefsDeviceNameCustomKey = 'v3.dartConnect.deviceNameCustom';
  static const _prefsPinKey = 'v3.dartConnect.pin';
  static const _prefsPreferredIpKey = 'v3.dartConnect.preferredIp';

  final Random _rng = Random.secure();
  HttpServer? _server;
  Timer? _beaconTimer;
  RawDatagramSocket? _responderSock;
  bool _running = false;
  int _port = 0;

  String _deviceId = '';
  String _deviceName = '';
  String _pin = '';
  String _preferredHostIp = '';
  String _accountSecret = '';
  Map<String, dynamic> _snapshot = const {};
  List<Map<String, dynamic>> _nasTracks = const [];

  final Map<String, Map<String, dynamic>> _tokens = {};
  final Map<String, Map<String, dynamic>> _discoveredPeers = {};
  final Map<String, int> _nonces = {};
  final Queue<Map<String, dynamic>> _pendingEvents = Queue();

  bool get isRunning => _running && _server != null;
  int get listenPort => _port;

  String get _platformTag {
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    if (Platform.isIOS) return 'ios';
    if (Platform.isLinux) return 'linux';
    return 'desktop';
  }

  String _defaultDeviceName() {
    final host = Platform.localHostname.trim();
    final suffix = Platform.isWindows
        ? '弥音 Windows'
        : (Platform.isMacOS
            ? '弥音 Mac'
            : (Platform.isLinux
                ? '弥音 Linux'
                : (Platform.isIOS ? '弥音 iPhone' : '弥音桌面端')));
    return host.isNotEmpty ? '$host · $suffix' : suffix;
  }

  Future<void> _ensureIdentity() async {
    if (_deviceId.isNotEmpty && _pin.length == 6) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _deviceId = (prefs.getString(_prefsDeviceIdKey) ?? '').trim();
      _deviceName = (prefs.getString(_prefsDeviceNameKey) ?? '').trim();
      final isCustomName = prefs.getBool(_prefsDeviceNameCustomKey) ?? false;
      _pin = (prefs.getString(_prefsPinKey) ?? '').trim();
      _preferredHostIp = (prefs.getString(_prefsPreferredIpKey) ?? '').trim();
      if (_deviceId.isEmpty) {
        _deviceId = '$_platformTag-${_randomHex(8)}';
        await prefs.setString(_prefsDeviceIdKey, _deviceId);
      }
      if (_deviceName.isEmpty ||
          (!isCustomName &&
              (_deviceName.contains('客厅电视') || _deviceName.contains('弥音电视')))) {
        _deviceName = _defaultDeviceName();
        await prefs.setString(_prefsDeviceNameKey, _deviceName);
      }
      if (_pin.length != 6) {
        _pin = _generatePin();
        await prefs.setString(_prefsPinKey, _pin);
      }
    } catch (_) {
      if (_deviceId.isEmpty) _deviceId = '$_platformTag-${_randomHex(8)}';
      if (_deviceName.isEmpty) _deviceName = _defaultDeviceName();
      if (_pin.length != 6) _pin = _generatePin();
    }
  }

  Future<Map<String, dynamic>> start({
    String accountSecret = '',
    String deviceName = '',
    int? bindPort,
  }) async {
    await _ensureIdentity();
    if (accountSecret.trim().isNotEmpty) _accountSecret = accountSecret.trim();
    if (deviceName.trim().isNotEmpty) _deviceName = deviceName.trim();
    if (!_running) {
      try {
        _server = await HttpServer.bind(
          InternetAddress.anyIPv4,
          bindPort ?? defaultHttpPort,
          shared: true,
        );
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
      }
      _port = _server!.port;
      _running = true;
      _server!.listen(_handleRequest, onError: (_) {});
      _startBeaconLoop();
      unawaited(_startDiscoveryResponder());
    }
    return await getInfo();
  }

  Future<Map<String, dynamic>> stop() async {
    _running = false;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    try {
      _responderSock?.close();
    } catch (_) {}
    _responderSock = null;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    _port = 0;
    return await getInfo();
  }

  Future<Map<String, dynamic>> rotatePin() async {
    await _ensureIdentity();
    _pin = _generatePin();
    _tokens.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsPinKey, _pin);
    } catch (_) {}
    return await getInfo();
  }

  Future<Map<String, dynamic>> setAccountSecret(String secret) async {
    await _ensureIdentity();
    _accountSecret = secret.trim();
    return await getInfo();
  }

  Future<Map<String, dynamic>> setDeviceName(String name) async {
    await _ensureIdentity();
    final clean = name.trim();
    if (clean.isNotEmpty) {
      _deviceName = clean.length > 28 ? clean.substring(0, 28) : clean;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsDeviceNameKey, _deviceName);
        await prefs.setBool(_prefsDeviceNameCustomKey, true);
      } catch (_) {}
      if (isRunning) {
        unawaited(_broadcastBeaconOnce());
      }
    }
    return await getInfo();
  }

  Future<Map<String, dynamic>> disconnectClient(String targetId) async {
    final clean = targetId.trim();
    if (clean.isNotEmpty) {
      _tokens.removeWhere((_, v) => (v['deviceId'] ?? '').toString() == clean);
    }
    return await getInfo();
  }

  void updateSnapshot(Map<String, dynamic> snapshot) {
    _snapshot = Map<String, dynamic>.from(snapshot);
  }

  Future<Map<String, dynamic>> updateLibrary(List<Map<String, dynamic>> tracks) async {
    _nasTracks = List<Map<String, dynamic>>.from(tracks);
    return await getInfo();
  }

  List<Map<String, dynamic>> pollEvents() {
    final out = <Map<String, dynamic>>[];
    while (_pendingEvents.isNotEmpty) {
      out.add(_pendingEvents.removeFirst());
    }
    return out;
  }

  Future<Map<String, dynamic>> setPreferredHostIp(String ip) async {
    await _ensureIdentity();
    _preferredHostIp = ip.trim();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_preferredHostIp.isEmpty) {
        await prefs.remove(_prefsPreferredIpKey);
      } else {
        await prefs.setString(_prefsPreferredIpKey, _preferredHostIp);
      }
    } catch (_) {}
    if (isRunning) {
      unawaited(_broadcastBeaconOnce());
    }
    return await getInfo();
  }

  Future<Map<String, dynamic>> getInfo() async {
    await _ensureIdentity();
    final candidates = await listCandidateLanIpv4s();
    final ip = (_preferredHostIp.isNotEmpty && candidates.contains(_preferredHostIp))
        ? _preferredHostIp
        : (candidates.isNotEmpty ? candidates.first : await detectLocalLanIpv4());
    final fp = _computeAccountFp(_accountSecret);
    final losslessCount = _nasTracks.where((t) {
      final fmt = (t['format'] ?? '').toString().toUpperCase();
      return const {'FLAC', 'WAV', 'ALAC', 'AIFF', 'DSF', 'DFF', 'DSD'}.contains(fmt);
    }).length;
    return {
      'running': isRunning,
      'deviceId': _deviceId,
      'deviceName': _deviceName,
      'platform': _platformTag,
      'hostIp': ip,
      'candidateIps': candidates,
      'port': _port,
      'pin': _pin,
      'pairingUrl': isRunning ? 'http://$ip:$_port/?pin=$_pin' : '',
      'accountFp': fp,
      'connectedClients': _tokens.values.toList(),
      'nasTrackCount': _nasTracks.length,
      'nasLosslessCount': losslessCount,
    };
  }

  void _startBeaconLoop() {
    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_broadcastBeaconOnce());
    });
    unawaited(_broadcastBeaconOnce());
  }

  Future<List<InternetAddress>> _collectBroadcastTargets() async {
    final targets = <String, InternetAddress>{};
    try {
      final candidates = await listCandidateLanIpv4s();
      for (final ip in candidates) {
        final parts = ip.split('.');
        if (parts.length == 4) {
          final bcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
          targets[bcast] = InternetAddress(bcast);
        }
      }
    } catch (_) {}
    targets['255.255.255.255'] = InternetAddress('255.255.255.255');
    return targets.values.toList();
  }

  Future<String> _activeLanIp() async {
    final candidates = await listCandidateLanIpv4s();
    if (_preferredHostIp.isNotEmpty && candidates.contains(_preferredHostIp)) {
      return _preferredHostIp;
    }
    return candidates.isNotEmpty ? candidates.first : await detectLocalLanIpv4();
  }

  Future<List<int>> _buildBeaconBytes() async {
    final ip = await _activeLanIp();
    return utf8.encode(jsonEncode({
      'app': 'melune',
      'proto': 'melune-connect/2',
      'v': 1,
      'deviceId': _deviceId,
      'deviceName': _deviceName,
      'platform': _platformTag,
      'hostIp': ip,
      'port': _port,
      'accountFp': _computeAccountFp(_accountSecret),
      'nasTrackCount': _nasTracks.length,
    }));
  }

  Map<String, dynamic>? ingestBeaconJsonForTest(
    String rawJson, {
    String senderIp = '',
    String localSubnetIp = '',
  }) =>
      _ingestBeaconText(
        rawJson,
        senderIp: senderIp,
        localIpHint: localSubnetIp,
      );

  Map<String, dynamic>? _ingestBeaconText(
    String raw, {
    required String senderIp,
    String localIpHint = '',
  }) {
    final clean = raw.trim();
    if (!clean.startsWith('{')) return null;
    try {
      final obj = jsonDecode(clean);
      if (obj is! Map) return null;
      final proto = (obj['proto'] ?? '').toString().toLowerCase();
      final app = (obj['app'] ?? '').toString().toLowerCase();
      if (!proto.contains('melune') && app != 'melune' && !obj.containsKey('port')) {
        return null;
      }
      final devId = (obj['deviceId'] ?? '').toString().trim();
      if (devId.isEmpty || devId == _deviceId) return null;
      final port = (obj['port'] as num?)?.toInt() ?? 0;
      if (port <= 0 || port > 65535) return null;

      final rawHostIp = (obj['hostIp'] ?? '').toString().trim();
      final cleanSender = senderIp.replaceFirst('::ffff:', '').trim();
      final localDot = localIpHint.lastIndexOf('.');
      final localPrefix = localDot > 0 ? localIpHint.substring(0, localDot) : '';
      String resolvedIp = '';
      if (cleanSender.isNotEmpty &&
          !isVirtualOrProxyAdapter('', cleanSender) &&
          localPrefix.isNotEmpty &&
          cleanSender.startsWith('$localPrefix.') &&
          !rawHostIp.startsWith('$localPrefix.')) {
        resolvedIp = cleanSender;
      } else if (rawHostIp.isNotEmpty && !isVirtualOrProxyAdapter('', rawHostIp)) {
        resolvedIp = rawHostIp;
      } else if (cleanSender.isNotEmpty && !isVirtualOrProxyAdapter('', cleanSender)) {
        resolvedIp = cleanSender;
      }
      if (resolvedIp.isEmpty) return null;

      final entry = <String, dynamic>{
        'deviceId': devId,
        'deviceName': (obj['deviceName'] ?? '弥音设备').toString(),
        'platform': (obj['platform'] ?? 'desktop').toString(),
        'hostIp': resolvedIp,
        'port': port,
        'accountFp': (obj['accountFp'] ?? '').toString(),
        'nasTrackCount': (obj['nasTrackCount'] as num?)?.toInt() ?? 0,
        'online': true,
        'lastSeenMs': DateTime.now().millisecondsSinceEpoch,
      };
      _discoveredPeers[devId] = entry;
      return entry;
    } catch (_) {
      return null;
    }
  }

  void _recordReverseHttpPeer(HttpRequest req, [Map<String, dynamic>? body]) {
    final hdrPort = int.tryParse(req.headers.value('x-melune-host-port') ?? '') ?? 0;
    final bodyPort = (body?['clientHostPort'] as num?)?.toInt() ?? 0;
    final port = hdrPort > 0 ? hdrPort : bodyPort;
    if (port <= 0 || port > 65535) return;
    final cid = (req.headers.value('x-melune-host-device-id') ??
            body?['clientDeviceId']?.toString() ??
            '')
        .trim();
    if (cid.isEmpty || cid == _deviceId) return;
    final peerIp = (req.connectionInfo?.remoteAddress.address ?? '')
        .replaceFirst('::ffff:', '')
        .trim();
    if (peerIp.isEmpty || isVirtualOrProxyAdapter('', peerIp)) return;
    final rawName = req.headers.value('x-melune-host-device-name') ??
        body?['clientDeviceName']?.toString() ??
        '弥音设备';
    String decodedName = rawName;
    try {
      decodedName = Uri.decodeComponent(rawName);
    } catch (_) {}
    final plat = (req.headers.value('x-melune-host-platform') ??
            body?['platform']?.toString() ??
            'mobile')
        .trim();
    final fp = (req.headers.value('x-melune-account-fp') ?? '').trim();
    _discoveredPeers[cid] = {
      'deviceId': cid,
      'deviceName': decodedName.trim().isNotEmpty ? decodedName.trim() : '弥音设备',
      'platform': plat,
      'hostIp': peerIp,
      'port': port,
      'accountFp': fp,
      'online': true,
      'lastSeenMs': DateTime.now().millisecondsSinceEpoch,
    };
  }

  Future<void> _startDiscoveryResponder() async {
    if (_responderSock != null) return;
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryUdpPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      _responderSock = sock;
      sock.listen((ev) async {
        if (ev != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        try {
          final msg = utf8.decode(dg.data).trim();
          if (msg.startsWith('{')) {
            final localIp = await _activeLanIp();
            _ingestBeaconText(msg, senderIp: dg.address.address, localIpHint: localIp);
            return;
          }
          if (isRunning && msg.contains('MELUNE_DISCOVER_PING')) {
            final reply = await _buildBeaconBytes();
            sock.send(reply, dg.address, dg.port);
            if (dg.port != discoveryUdpPort) {
              sock.send(reply, dg.address, discoveryUdpPort);
            }
          }
        } catch (_) {}
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> _broadcastBeaconOnce() async {
    if (!isRunning) return;
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final payload = await _buildBeaconBytes();
      final targets = await _collectBroadcastTargets();
      for (final t in targets) {
        try {
          sock.send(payload, t, discoveryUdpPort);
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      sock?.close();
    }
  }

  List<Map<String, dynamic>> _harvestLivePeers() {
    final cutoff = DateTime.now().millisecondsSinceEpoch - 35000;
    _discoveredPeers.removeWhere(
      (id, p) => id == _deviceId || ((p['lastSeenMs'] as num?)?.toInt() ?? 0) < cutoff,
    );
    final out = _discoveredPeers.values
        .map((m) => Map<String, dynamic>.from(m))
        .toList()
      ..sort(
        (a, b) => (((b['lastSeenMs'] as num?)?.toInt() ?? 0))
            .compareTo(((a['lastSeenMs'] as num?)?.toInt() ?? 0)),
      );
    return out;
  }

  Future<List<Map<String, dynamic>>> discoverLanPeers({int timeoutMs = 2600}) async {
    await _ensureIdentity();
    await _startDiscoveryResponder();
    final localIp = await _activeLanIp();
    RawDatagramSocket? sock;
    try {
      // CRITICAL: Bind ephemeral port (0) so unicast replies NEVER collide with _responderSock on 43827!
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final pingBytes = utf8.encode('MELUNE_DISCOVER_PING');
      final targets = await _collectBroadcastTargets();
      void sendPing() {
        for (final t in targets) {
          try {
            sock?.send(pingBytes, t, discoveryUdpPort);
          } catch (_) {}
        }
      }

      final sub = sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        try {
          final raw = utf8.decode(dg.data).trim();
          _ingestBeaconText(raw, senderIp: dg.address.address, localIpHint: localIp);
        } catch (_) {}
      });

      final totalMs = timeoutMs.clamp(800, 5000);
      sendPing();
      await Future<void>.delayed(Duration(milliseconds: totalMs ~/ 3));
      sendPing();
      await Future<void>.delayed(Duration(milliseconds: totalMs ~/ 3));
      sendPing();
      await Future<void>.delayed(Duration(milliseconds: totalMs - 2 * (totalMs ~/ 3)));
      await sub.cancel();
    } catch (_) {
    } finally {
      sock?.close();
    }
    return _harvestLivePeers();
  }

  Future<void> _handleRequest(HttpRequest req) async {
    req.response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Headers', 'Content-Type, Authorization, X-Melune-Host-Port, X-Melune-Host-Device-Id')
      ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');

    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    final path = req.uri.path;
    final method = req.method.toUpperCase();
    _recordReverseHttpPeer(req);

    try {
      if (method == 'GET' && (path == '/' || path == '/index.html')) {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.html;
        req.response.write(_buildWebRemoteHtml());
        await req.response.close();
        return;
      }

      if (method == 'GET' && path == '/api/v1/challenge') {
        final nonce = _randomHex(12);
        _nonces[nonce] = DateTime.now().millisecondsSinceEpoch;
        await _sendJson(req.response, HttpStatus.ok, {
          'nonce': nonce,
          'deviceId': _deviceId,
          'deviceName': _deviceName,
          'platform': _platformTag,
          'accountFp': _computeAccountFp(_accountSecret),
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/auth/auto') {
        final body = await _readJsonBody(req);
        _recordReverseHttpPeer(req, body);
        final nonce = (body['nonce'] ?? '').toString();
        final cid = (body['clientDeviceId'] ?? '').toString().trim();
        final cname = (body['clientDeviceName'] ?? '弥音客户端').toString();
        final cplat = (body['platform'] ?? 'android').toString();
        final proof = (body['proof'] ?? '').toString().trim().toLowerCase();
        final issuedAt = _nonces.remove(nonce);
        final fresh = issuedAt != null &&
            DateTime.now().millisecondsSinceEpoch - issuedAt < 45000;
        if (fresh && _accountSecret.isNotEmpty && cid.isNotEmpty) {
          final expected = _computeAutoProof(_accountSecret, nonce, cid);
          if (expected == proof) {
            final token = _issueClientToken(req, cid, cname, cplat);
            await _sendJson(req.response, HttpStatus.ok, {
              'ok': true,
              'token': token,
              'deviceId': _deviceId,
              'deviceName': _deviceName,
              'platform': _platformTag,
            });
            return;
          }
        }
        await _sendJson(req.response, HttpStatus.forbidden, {
          'ok': false,
          'error': '账号指纹或自动握手校验失败',
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/auth/pair') {
        final body = await _readJsonBody(req);
        _recordReverseHttpPeer(req, body);
        final pin = (body['pin'] ?? '').toString().trim();
        final cid = (body['clientDeviceId'] ?? 'client-${_randomHex(4)}').toString().trim();
        final cname = (body['clientDeviceName'] ?? '弥音客户端').toString();
        final cplat = (body['platform'] ?? 'mobile').toString();
        if (pin.isNotEmpty && pin == _pin) {
          final token = _issueClientToken(req, cid, cname, cplat);
          await _sendJson(req.response, HttpStatus.ok, {
            'ok': true,
            'token': token,
            'deviceId': _deviceId,
            'deviceName': _deviceName,
            'platform': _platformTag,
          });
          return;
        }
        await _sendJson(req.response, HttpStatus.forbidden, {
          'ok': false,
          'error': '配对码错误或已过期',
        });
        return;
      }

      // Authenticated routes: require `Authorization: Bearer <token>` or `?token=`
      final authHdr = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
      var bearer = '';
      if (authHdr.toLowerCase().startsWith('bearer ')) {
        bearer = authHdr.substring(7).trim();
      } else {
        bearer = (req.uri.queryParameters['token'] ?? '').trim();
      }
      final peer = _tokens[bearer];
      if (peer == null) {
        await _sendJson(req.response, HttpStatus.unauthorized, {
          'ok': false,
          'error': '未授权，请重新配对',
        });
        return;
      }
      peer['lastSeenMs'] = DateTime.now().millisecondsSinceEpoch;
      peer['online'] = true;

      if (method == 'POST' && path == '/api/v1/auth/disconnect') {
        _tokens.remove(bearer);
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        return;
      }

      if (method == 'GET' && path == '/api/v1/status') {
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'deviceId': _deviceId,
          'deviceName': _deviceName,
          'platform': _platformTag,
          'playback': _snapshot,
          'nasTrackCount': _nasTracks.length,
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/control') {
        final body = await _readJsonBody(req);
        _pushEvent({
          'type': 'remote-command',
          'data': {
            'command': (body['command'] ?? body['action'] ?? body['cmd'] ?? '').toString(),
            'value': body['value'],
            'positionMs': body['positionMs'],
          },
        });
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        return;
      }

      if (method == 'POST' && path == '/api/v1/handoff/push') {
        final body = await _readJsonBody(req);
        _pushEvent({
          'type': 'handoff-incoming',
          'data': {'payload': body},
        });
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        return;
      }

      if (method == 'GET' && path == '/api/v1/handoff/pull') {
        _pushEvent({
          'type': 'handoff-pulled',
          'data': {
            'toDeviceId': peer['deviceId'] ?? '',
            'toDeviceName': peer['deviceName'] ?? '远端设备',
          },
        });
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'playback': _snapshot,
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/queue/insert-next') {
        final body = await _readJsonBody(req);
        _pushEvent({
          'type': 'queue-insert-next',
          'data': {
            'payload': body,
            'fromDeviceId': peer['deviceId'] ?? '',
            'fromDeviceName': peer['deviceName'] ?? '远端设备',
          },
        });
        await _sendJson(req.response, HttpStatus.ok, {'ok': true});
        return;
      }

      if (method == 'GET' && path == '/api/v1/library/local') {
        final q = (req.uri.queryParameters['q'] ?? '').trim().toLowerCase();
        final tracks = q.isEmpty
            ? _nasTracks
            : _nasTracks.where((t) {
                return (t['title'] ?? '').toString().toLowerCase().contains(q) ||
                    (t['artist'] ?? '').toString().toLowerCase().contains(q) ||
                    (t['album'] ?? '').toString().toLowerCase().contains(q);
              }).toList();
        await _sendJson(req.response, HttpStatus.ok, {
          'ok': true,
          'total': tracks.length,
          'tracks': tracks,
        });
        return;
      }

      if ((method == 'GET' || method == 'HEAD') && path == '/api/v1/stream/local') {
        final id = (req.uri.queryParameters['id'] ?? '').trim();
        final match = _nasTracks.where((t) => (t['id'] ?? '').toString() == id).firstOrNull;
        final filePath = (match?['path'] ?? '').toString();
        final file = filePath.isNotEmpty ? File(filePath) : null;
        if (file == null || !await file.exists()) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final len = await file.length();
        req.response.headers
          ..set(HttpHeaders.acceptRangesHeader, 'bytes')
          ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
        final rangeHdr = req.headers.value(HttpHeaders.rangeHeader);
        if (rangeHdr != null && rangeHdr.startsWith('bytes=')) {
          final parts = rangeHdr.substring(6).split('-');
          final start = int.tryParse(parts[0].trim()) ?? 0;
          final end = (parts.length > 1 && parts[1].trim().isNotEmpty)
              ? (int.tryParse(parts[1].trim()) ?? (len - 1)).clamp(start, len - 1)
              : len - 1;
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers
            ..set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len')
            ..set(HttpHeaders.contentLengthHeader, end - start + 1);
          if (method != 'HEAD') {
            await req.response.addStream(file.openRead(start, end + 1));
          }
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentLengthHeader, len);
        if (method != 'HEAD') {
          await req.response.addStream(file.openRead());
        }
        await req.response.close();
        return;
      }

      await _sendJson(req.response, HttpStatus.notFound, {
        'ok': false,
        'error': 'Unknown route: $path',
      });
    } catch (_) {
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  String _issueClientToken(
    HttpRequest req,
    String cid,
    String cname,
    String cplat,
  ) {
    final token = _randomHex(20);
    final peerIp = req.connectionInfo?.remoteAddress.address ?? '';
    _tokens[token] = {
      'deviceId': cid,
      'deviceName': cname,
      'platform': cplat,
      'hostIp': peerIp,
      'port': int.tryParse(req.headers.value('x-melune-host-port') ?? '') ?? 0,
      'paired': true,
      'online': true,
      'lastSeenMs': DateTime.now().millisecondsSinceEpoch,
    };
    _pushEvent({
      'type': 'peer-connected',
      'data': {'deviceId': cid, 'deviceName': cname},
    });
    return token;
  }

  void _pushEvent(Map<String, dynamic> ev) {
    if (_pendingEvents.length > 100) _pendingEvents.removeFirst();
    _pendingEvents.addLast(ev);
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
    final raw = await utf8.decoder.bind(req).join();
    if (raw.trim().isEmpty) return const {};
    final dec = jsonDecode(raw);
    return dec is Map ? Map<String, dynamic>.from(dec) : const {};
  }

  Future<void> _sendJson(
    HttpResponse resp,
    int status,
    Map<String, dynamic> body,
  ) async {
    resp.statusCode = status;
    resp.headers.contentType = ContentType.json;
    resp.write(jsonEncode(body));
    await resp.close();
  }

  /// Strictly rejects Clash/mihomo TUN (`198.18.*`), VMware (`VMnet`), VirtualBox,
  /// WSL/Hyper-V (`vEthernet`), Tailscale/CGNAT (`100.64..127.*`), Link-local (`169.254.*`),
  /// Docker, ZeroTier, WireGuard, and loopback interfaces.
  static bool isVirtualOrProxyAdapter(String interfaceName, String ip) {
    final cleanIp = ip.trim();
    if (cleanIp.isEmpty ||
        cleanIp.startsWith('127.') ||
        cleanIp == '0.0.0.0' ||
        cleanIp.startsWith('169.254.') ||
        cleanIp.startsWith('198.18.') ||
        cleanIp.startsWith('198.19.')) {
      return true;
    }
    final parts = cleanIp.split('.');
    if (parts.length == 4) {
      final p0 = int.tryParse(parts[0]) ?? -1;
      final p1 = int.tryParse(parts[1]) ?? -1;
      // Carrier-Grade NAT / Tailscale (100.64.0.0/10)
      if (p0 == 100 && p1 >= 64 && p1 <= 127) return true;
    }

    final n = interfaceName.trim().toLowerCase();
    if (n.isNotEmpty) {
      const blockedKeywords = [
        'vethernet',
        'loopback',
        'tun',
        'tap',
        'utun',
        'wintun',
        'wsl',
        'clash',
        'mihomo',
        'meta',
        'sing-box',
        'nekobox',
        'vmware',
        'vmnet',
        'virtualbox',
        'vbox',
        'hyper-v',
        'docker',
        'zerotier',
        'tailscale',
        'wireguard',
        'nordlynx',
        'hamachi',
        'radmin',
        'npcap',
        'bluetooth',
      ];
      for (final kw in blockedKeywords) {
        if (n.contains(kw)) return true;
      }
    }
    return false;
  }

  static int _scoreLanCandidate(String ifaceName, String ip) {
    var score = 0;
    final n = ifaceName.toLowerCase();
    if (n.contains('wi-fi') ||
        n.contains('wifi') ||
        n.contains('wlan') ||
        n.contains('无线')) {
      score += 50;
    } else if (n.contains('ethernet') ||
        n.contains('以太网') ||
        n.startsWith('en') ||
        n.startsWith('eth')) {
      score += 45;
    }
    if (ip.startsWith('192.168.')) {
      // Deprioritize VirtualBox default host-only subnet 192.168.56.x
      score += ip.startsWith('192.168.56.') ? 5 : 40;
    } else if (ip.startsWith('10.')) {
      score += 32;
    } else if (ip.startsWith('172.')) {
      final p1 = int.tryParse(ip.split('.')[1]) ?? 0;
      if (p1 >= 16 && p1 <= 31) score += 20;
    }
    return score;
  }

  /// Lists all physical LAN IPv4 addresses sorted with the primary outbound Wi-Fi / Ethernet first.
  static Future<List<String>> listCandidateLanIpv4s() async {
    final scored = <({String ip, int score})>[];
    final seen = <String>{};
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address.trim();
          if (isVirtualOrProxyAdapter(iface.name, ip)) continue;
          if (!seen.add(ip)) continue;
          scored.add((ip: ip, score: _scoreLanCandidate(iface.name, ip)));
        }
      }
    } catch (_) {}
    scored.sort((a, b) => b.score.compareTo(a.score));
    // Exclude VirtualBox 192.168.56.1 when a higher-priority physical LAN IP exists
    if (scored.length > 1 && scored.first.score >= 40) {
      scored.removeWhere((e) => e.ip == '192.168.56.1');
    }
    return scored.map((e) => e.ip).toList();
  }

  static Future<String> detectLocalLanIpv4() async {
    final candidates = await listCandidateLanIpv4s();
    return candidates.isNotEmpty ? candidates.first : '127.0.0.1';
  }

  String _generatePin() => _rng.nextInt(1000000).toString().padLeft(6, '0');

  String _randomHex(int byteLen) {
    final sb = StringBuffer();
    for (var i = 0; i < byteLen; i++) {
      sb.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  String _computeAccountFp(String secret) {
    final clean = secret.trim();
    if (clean.isEmpty) return '';
    final bytes = crypto.sha256.convert(utf8.encode('melune-fp-v1:$clean')).bytes;
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().substring(0, 24);
  }

  String _computeAutoProof(String secret, String nonce, String cid) {
    final mac = crypto.Hmac(crypto.sha256, utf8.encode(secret.trim()));
    return mac
        .convert(utf8.encode('$nonce:$cid'))
        .bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  String _buildWebRemoteHtml() => '''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>弥音接力 2.0 · 网页遥控</title>
<style>body{margin:0;padding:24px;font-family:-apple-system,sans-serif;background:#0c0e14;color:#f5f6fa;text-align:center}
.card{max-width:380px;margin:24px auto;padding:24px;border-radius:24px;background:#161925;border:1px solid rgba(255,255,255,.12)}
button{margin:6px;padding:12px 18px;border:0;border-radius:999px;background:#3456be;color:#fff;font-weight:700;cursor:pointer}
</style></head><body><div class="card"><h2>弥音接力 2.0</h2><p id="s">正在配对…</p>
<div><button onclick="cmd('prev')">上一首</button><button onclick="cmd('toggle')">播放/暂停</button><button onclick="cmd('next')">下一首</button></div>
</div><script>
const pin=new URLSearchParams(location.search).get('pin')||'';
let tok='';
async function init(){const r=await fetch('/api/v1/auth/pair',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({pin,clientDeviceId:'web-'+Date.now(),clientDeviceName:'浏览器遥控',platform:'web'})}).then(x=>x.json());if(r.ok){tok=r.token;poll();}else{document.getElementById('s').textContent=r.error||'配对失败';}}
async function poll(){if(!tok)return;const r=await fetch('/api/v1/status',{headers:{Authorization:'Bearer '+tok}}).then(x=>x.json());if(r.ok&&r.playback){document.getElementById('s').textContent=(r.playback.title||'等待播放')+' — '+(r.playback.artist||'');}setTimeout(poll,2500);}
async function cmd(c){if(!tok)return;await fetch('/api/v1/control',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+tok},body:JSON.stringify({command:c})});setTimeout(poll,300);}
init();</script></body></html>''';
}
