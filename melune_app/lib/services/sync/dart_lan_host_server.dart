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
  static const _prefsPinKey = 'v3.dartConnect.pin';

  final Random _rng = Random.secure();
  HttpServer? _server;
  Timer? _beaconTimer;
  RawDatagramSocket? _responderSock;
  bool _running = false;
  int _port = 0;

  String _deviceId = '';
  String _deviceName = '';
  String _pin = '';
  String _accountSecret = '';
  Map<String, dynamic> _snapshot = const {};
  List<Map<String, dynamic>> _nasTracks = const [];

  final Map<String, Map<String, dynamic>> _tokens = {};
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

  Future<void> _ensureIdentity() async {
    if (_deviceId.isNotEmpty && _pin.length == 6) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _deviceId = (prefs.getString(_prefsDeviceIdKey) ?? '').trim();
      _deviceName = (prefs.getString(_prefsDeviceNameKey) ?? '').trim();
      _pin = (prefs.getString(_prefsPinKey) ?? '').trim();
      if (_deviceId.isEmpty) {
        _deviceId = '$_platformTag-${_randomHex(8)}';
        await prefs.setString(_prefsDeviceIdKey, _deviceId);
      }
      if (_deviceName.isEmpty) {
        final host = Platform.localHostname.trim();
        final suffix = Platform.isIOS ? '弥音 iPhone' : '弥音桌面端';
        _deviceName = host.isNotEmpty ? '$host · $suffix' : suffix;
        await prefs.setString(_prefsDeviceNameKey, _deviceName);
      }
      if (_pin.length != 6) {
        _pin = _generatePin();
        await prefs.setString(_prefsPinKey, _pin);
      }
    } catch (_) {
      if (_deviceId.isEmpty) _deviceId = '$_platformTag-${_randomHex(8)}';
      if (_deviceName.isEmpty) _deviceName = '弥音桌面端';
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
    if (name.trim().isNotEmpty) {
      _deviceName = name.trim();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefsDeviceNameKey, _deviceName);
      } catch (_) {}
    }
    return await getInfo();
  }

  Future<Map<String, dynamic>> disconnectClient(String targetId) async {
    _tokens.removeWhere((_, v) => v['deviceId'] == targetId.trim());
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

  Future<Map<String, dynamic>> getInfo() async {
    await _ensureIdentity();
    final ip = await detectLocalLanIpv4();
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
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('vethernet') ||
            name.contains('loopback') ||
            name.contains('tun') ||
            name.contains('tap') ||
            name.contains('wsl')) {
          continue;
        }
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            final bcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
            targets[bcast] = InternetAddress(bcast);
          }
        }
      }
    } catch (_) {}
    targets['255.255.255.255'] = InternetAddress('255.255.255.255');
    return targets.values.toList();
  }

  Future<List<int>> _buildBeaconBytes() async {
    final ip = await detectLocalLanIpv4();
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

  Future<void> _startDiscoveryResponder() async {
    try {
      _responderSock?.close();
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryUdpPort,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      _responderSock = sock;
      sock.listen((ev) async {
        if (ev != RawSocketEvent.read || !isRunning) return;
        final dg = sock.receive();
        if (dg == null) return;
        try {
          final msg = utf8.decode(dg.data).trim();
          if (msg.contains('MELUNE_DISCOVER_PING')) {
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

  Future<List<Map<String, dynamic>>> discoverLanPeers({int timeoutMs = 3400}) async {
    await _ensureIdentity();
    final found = <String, Map<String, dynamic>>{};
    RawDatagramSocket? sock;
    try {
      try {
        sock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          discoveryUdpPort,
          reuseAddress: true,
        );
      } catch (_) {
        sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      }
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
      sendPing();
      final sub = sock.listen((ev) {
        if (ev != RawSocketEvent.read) return;
        final dg = sock?.receive();
        if (dg == null) return;
        try {
          final raw = utf8.decode(dg.data).trim();
          if (!raw.startsWith('{')) return;
          final obj = jsonDecode(raw);
          if (obj is! Map) return;
          final devId = (obj['deviceId'] ?? '').toString().trim();
          if (devId.isEmpty || devId == _deviceId) return;
          final port = (obj['port'] as num?)?.toInt() ?? 0;
          if (port <= 0 || port > 65535) return;
          final hostIp = (obj['hostIp'] ?? '').toString().trim().isNotEmpty
              ? obj['hostIp'].toString().trim()
              : dg.address.address;
          found[devId] = {
            'deviceId': devId,
            'deviceName': (obj['deviceName'] ?? '弥音设备').toString(),
            'platform': (obj['platform'] ?? 'desktop').toString(),
            'hostIp': hostIp,
            'port': port,
            'accountFp': (obj['accountFp'] ?? '').toString(),
            'online': true,
          };
        } catch (_) {}
      });
      final totalMs = timeoutMs.clamp(800, 5000);
      await Future<void>.delayed(Duration(milliseconds: totalMs ~/ 2));
      sendPing();
      await Future<void>.delayed(Duration(milliseconds: totalMs - totalMs ~/ 2));
      await sub.cancel();
    } catch (_) {
    } finally {
      sock?.close();
    }
    return found.values.toList();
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

  static Future<String> detectLocalLanIpv4() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String fallback = '127.0.0.1';
      for (final iface in ifaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('vethernet') ||
            name.contains('loopback') ||
            name.contains('tun') ||
            name.contains('tap') ||
            name.contains('wsl')) {
          continue;
        }
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') || ip.startsWith('10.') || ip.startsWith('172.')) {
            return ip;
          }
          if (fallback == '127.0.0.1') fallback = ip;
        }
      }
      return fallback;
    } catch (_) {
      return '127.0.0.1';
    }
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
