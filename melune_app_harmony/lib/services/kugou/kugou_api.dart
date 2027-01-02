import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/kugou/kugou_crypto.dart';
import 'package:melune_v3/services/lyrics/krc_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:melune_v3/services/storage/melune_debug_log.dart';

/// 酷狗取址链路验收日志开关（批次 1 联调期置 true，验收完请改回 false）。
const bool kMeluneKgResolveDebug = false;

class KugouDeviceIdentity {
  KugouDeviceIdentity({
    required this.guid,
    required this.mid,
    required this.dfid,
    required this.mac,
    required this.dev,
  });

  final String guid;
  final String mid;
  String dfid;
  final String mac;
  final String dev;

  Map<String, dynamic> toJson() => {
    'guid': guid,
    'mid': mid,
    'dfid': dfid,
    'mac': mac,
    'dev': dev,
  };

  factory KugouDeviceIdentity.fromJson(Map<String, dynamic> j) => KugouDeviceIdentity(
    guid: (j['guid'] ?? '').toString(),
    mid: (j['mid'] ?? '').toString(),
    dfid: (j['dfid'] ?? '-').toString(),
    mac: (j['mac'] ?? '').toString(),
    dev: (j['dev'] ?? '').toString(),
  );
}

class KugouResponse {
  const KugouResponse({
    required this.status,
    required this.body,
    this.rawBytes,
  });

  final int status;
  final Map<String, dynamic> body;
  final List<int>? rawBytes;
}

class KugouQrSession {
  const KugouQrSession({required this.key, required this.qrUrl, this.rawBase64 = ''});
  final String key;
  final String qrUrl;
  final String rawBase64;
}

class KugouWxSession {
  const KugouWxSession({
    required this.uuid,
    required this.qrUrl,
    required this.rawBase64,
  });
  final String uuid;
  final String qrUrl;
  final String rawBase64;
}

class KugouWxPollResult {
  const KugouWxPollResult({required this.errCode, this.wxCode = ''});
  final int errCode;
  final String wxCode;
}

class KugouQrPollResult {
  const KugouQrPollResult({
    required this.status,
    this.nickname = '',
    this.avatarUrl = '',
    this.token = '',
    this.userid = '',
  });

  /// 0 = expired, 1 = waiting scan, 2 = scanned waiting confirm, 4 = success
  final int status;
  final String nickname;
  final String avatarUrl;
  final String token;
  final String userid;
}

class ExtractedQualityHashes {
  const ExtractedQualityHashes({
    this.high,
    this.flac,
    this.ogg320,
    this.mp3320,
    this.ogg128,
    this.mp3128,
  });

  final String? high;
  final String? flac;
  final String? ogg320;
  final String? mp3320;
  final String? ogg128;
  final String? mp3128;

  Set<AudioQuality> get availableQualities {
    final out = <AudioQuality>{};
    if ((mp3128 ?? '').isNotEmpty || (ogg128 ?? '').isNotEmpty) {
      out.add(AudioQuality.standard);
    }
    if ((mp3320 ?? '').isNotEmpty || (ogg320 ?? '').isNotEmpty) {
      out.add(AudioQuality.high320);
    }
    if ((flac ?? '').isNotEmpty) {
      out.add(AudioQuality.flac);
    }
    if ((high ?? '').isNotEmpty) {
      out.add(AudioQuality.hiRes);
    }
    return out;
  }
}

class ResolvedPlayStream {
  const ResolvedPlayStream({
    required this.url,
    required this.quality,
    this.isTrial = false,
    this.durationMs = 0,
    this.headers,
    this.audioTrackIndex = -1,
    this.sourceLabel,
    this.availableQualities,
    this.qualityCapReason,
  });

  final String url;
  final AudioQuality quality;
  final bool isTrial;
  final int durationMs;
  final Map<String, String>? headers;
  final int audioTrackIndex;
  final String? sourceLabel;
  final Set<AudioQuality>? availableQualities;
  final String? qualityCapReason;
}

class AudioMatchResult {
  const AudioMatchResult({
    required this.song,
    this.scorePct = 95,
  });

  final Song song;
  final int scorePct;
}

class CloudUploadProgress {
  const CloudUploadProgress({
    required this.stage,
    required this.percent,
    required this.uploadedBytes,
    required this.totalBytes,
  });

  final String stage;
  final int percent;
  final int uploadedBytes;
  final int totalBytes;
}

/// Pure-Dart KuGou Concept (Lite) API Engine — Zero WebView, Zero CORS, Native Speed.
class KugouApi {
  KugouApi._();
  static final KugouApi instance = KugouApi._();

  static const _deviceStorageKey = 'melune_v3.kugou.device.v1';

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 30);

  KugouDeviceIdentity? _device;
  AccountProfile? _activeAccount;
  bool _registeringDev = false;

  static int? _toInt(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) {
      final s = v.trim();
      if (s.isEmpty) return null;
      return int.tryParse(s) ?? double.tryParse(s)?.toInt();
    }
    return null;
  }

  void setActiveAccount(AccountProfile? account) {
    _activeAccount = account;
  }

  Future<KugouDeviceIdentity> ensureDeviceIdentity() async {
    if (_device != null) {
      if (_device!.dfid.isEmpty || _device!.dfid == '-') {
        await _registerDevIfNeeded();
      }
      return _device!;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_deviceStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final id = KugouDeviceIdentity.fromJson(decoded);
          if (id.guid.isNotEmpty && id.mid.isNotEmpty) {
            _device = id;
            if (id.dfid == '-' || id.dfid.isEmpty) {
              await _registerDevIfNeeded();
            }
            return id;
          }
        }
      }
    } catch (_) {}

    final guid = KugouCrypto.generateGuid();
    final mid = KugouCrypto.calculateMid(guid);
    final mac = List.generate(6, (_) => KugouCrypto.randomHex(2).toUpperCase()).join(':');
    final dev = KugouCrypto.randomString(10);
    _device = KugouDeviceIdentity(
      guid: guid,
      mid: mid,
      dfid: '-',
      mac: mac,
      dev: dev,
    );
    await _persistDevice();
    await _registerDevIfNeeded();
    return _device!;
  }

  Future<void> forceRefreshDfid() async {
    final d = _device ?? await ensureDeviceIdentity();
    d.dfid = '-';
    await _registerDevIfNeeded();
  }

  Future<void> _persistDevice() async {
    final d = _device;
    if (d == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_deviceStorageKey, jsonEncode(d.toJson()));
    } catch (_) {}
  }

  Future<void> _registerDevIfNeeded() async {
    if (_registeringDev) return;
    final dev = _device;
    if (dev == null) return;
    if (dev.dfid.isNotEmpty && dev.dfid != '-') return;
    _registeringDev = true;
    try {
      final dataMap = <String, dynamic>{
        'availableRamSize': 4983533568,
        'availableRomSize': 48114719,
        'availableSDSize': 48114717,
        'basebandVer': '',
        'batteryLevel': 100,
        'batteryStatus': 3,
        'brand': 'Xiaomi',
        'buildSerial': 'unknown',
        'device': 'marble',
        'imei': dev.guid,
        'imsi': '',
        'manufacturer': 'Xiaomi',
        'uuid': dev.guid,
        'accelerometer': false,
        'accelerometerValue': '',
        'gravity': false,
        'gravityValue': '',
        'gyroscope': false,
        'gyroscopeValue': '',
        'light': false,
        'lightValue': '',
        'magnetic': false,
        'magneticValue': '',
        'orientation': false,
        'orientationValue': '',
        'pressure': false,
        'pressureValue': '',
        'step_counter': false,
        'step_counterValue': '',
        'temperature': false,
        'temperatureValue': '',
      };
      final aes = KugouCrypto.playlistAesEncrypt(dataMap);
      final p = KugouCrypto.rsaEncryptPkcs1Hex({
        'aes': aes.key,
        'uid': int.tryParse(_activeAccount?.userid ?? '0') ?? 0,
        'token': _activeAccount?.token ?? '',
      });
      final res = await _request(
        baseUrl: 'https://userservice.kugou.com',
        path: '/risk/v3/r_register_dev',
        method: 'POST',
        params: {'part': 1, 'platid': 1, 'p': p},
        rawBody: aes.str,
        binaryResponse: true,
      );
      if (res.rawBytes != null && res.rawBytes!.isNotEmpty) {
        final dec = KugouCrypto.playlistAesDecrypt(
          base64Str: base64Encode(res.rawBytes!),
          key: aes.key,
        );
        if (dec is Map && dec['status'] == 1 && dec['data'] is Map) {
          final newDfid = (dec['data']['dfid'] ?? '').toString().trim();
          if (newDfid.isNotEmpty) {
            dev.dfid = newDfid;
            await _persistDevice();
          }
        }
      }
    } catch (_) {
      // Fallback gracefully with '-' dfid
    } finally {
      _registeringDev = false;
    }
  }

  Future<KugouResponse> _request({
    String baseUrl = 'https://gateway.kugou.com',
    required String path,
    String method = 'GET',
    Map<String, dynamic>? params,
    Object? jsonBody,
    String? rawBody,
    List<int>? rawBytesBody,
    Map<String, String>? extraHeaders,
    String encryptType = 'android',
    bool clearDefaultParams = false,
    bool encryptKey = false,
    bool notSign = false,
    bool ensureValidDfid = false,
    bool binaryResponse = false,
    AccountProfile? authOverride,
  }) async {
    final dev = await ensureDeviceIdentity();
    final acc = authOverride ?? _activeAccount;
    final token = acc?.token ?? '';
    final userid = int.tryParse(acc?.userid ?? '0') ?? 0;
    final clienttime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var dfid = dev.dfid.isNotEmpty ? dev.dfid : '-';
    if (ensureValidDfid && (dfid == '-' || dfid.isEmpty)) {
      dfid = KugouCrypto.randomString(24);
    }

    final finalParams = <String, dynamic>{};
    if (!clearDefaultParams) {
      finalParams['dfid'] = dfid;
      finalParams['mid'] = dev.mid;
      finalParams['uuid'] = '-';
      finalParams['appid'] = KugouCrypto.liteAppid;
      finalParams['clientver'] = KugouCrypto.liteClientver;
      finalParams['clienttime'] = clienttime;
      if (token.isNotEmpty) finalParams['token'] = token;
      if (userid != 0) finalParams['userid'] = userid;
    }
    if (params != null) {
      for (final e in params.entries) {
        if (e.value != null) finalParams[e.key] = e.value;
      }
    }

    if (encryptKey && finalParams['hash'] != null) {
      finalParams['key'] = KugouCrypto.signKey(
        hash: finalParams['hash'].toString(),
        mid: finalParams['mid']?.toString() ?? dev.mid,
        userid: (finalParams['userid'] ?? userid).toString(),
        appid: _toInt(finalParams['appid']) ?? KugouCrypto.liteAppid,
      );
    }

    final bodyString = rawBody ?? (jsonBody != null ? jsonEncode(jsonBody) : '');

    if (!notSign) {
      if (encryptType == 'web') {
        finalParams['signature'] = KugouCrypto.signatureWebParams(
          finalParams,
          body: bodyString,
        );
      } else if (encryptType == 'android') {
        finalParams['signature'] = KugouCrypto.signatureAndroidParams(
          finalParams,
          body: bodyString,
        );
      }
    }

    final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final rel = path.startsWith('/') ? path : '/$path';
    final qs = finalParams.entries
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent('${e.value}')}')
        .join('&');
    final uri = Uri.parse(qs.isNotEmpty ? '$base$rel?$qs' : '$base$rel');

    final req = await _http.openUrl(method.toUpperCase(), uri);
    req.headers.set('User-Agent', 'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi');
    req.headers.set('dfid', dfid);
    req.headers.set('mid', dev.mid);
    req.headers.set('clienttime', '${finalParams['clienttime'] ?? clienttime}');
    req.headers.set('kg-rc', '1');
    req.headers.set('kg-thash', '5d816a0');
    req.headers.set('kg-rec', '1');
    req.headers.set('kg-rf', 'B9EDA08A64250DEFFBCADDEE00F8F25F');
    if (extraHeaders != null) {
      extraHeaders.forEach((k, v) => req.headers.set(k, v));
    }

    if (rawBytesBody != null && method.toUpperCase() != 'GET') {
      req.headers.contentLength = rawBytesBody.length;
      req.add(rawBytesBody);
    } else if (bodyString.isNotEmpty && method.toUpperCase() != 'GET') {
      if (jsonBody != null && extraHeaders?['Content-Type'] == null) {
        req.headers.set('Content-Type', 'application/json; charset=utf-8');
      }
      final bytes = utf8.encode(bodyString);
      req.headers.contentLength = bytes.length;
      req.add(bytes);
    } else if (method.toUpperCase() != 'GET') {
      req.headers.contentLength = 0;
    }

    final resp = await req.close().timeout(const Duration(seconds: 15));
    final respBytes = await resp.fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));

    if (binaryResponse) {
      return KugouResponse(status: resp.statusCode, body: const {}, rawBytes: respBytes);
    }

    final text = utf8.decode(respBytes, allowMalformed: true).trim();
    Map<String, dynamic> parsed = {};
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          parsed = decoded;
        } else if (decoded is List) {
          parsed = {'data': decoded};
        }
      } catch (_) {}
    }
    return KugouResponse(status: resp.statusCode, body: parsed, rawBytes: respBytes);
  }

  // ==================== AUTHENTICATION ====================

  Future<KugouQrSession?> createLoginQr() async {
    final res = await _request(
      baseUrl: 'https://login-user.kugou.com',
      path: '/v2/qrcode',
      method: 'GET',
      encryptType: 'web',
      clearDefaultParams: false,
      params: {
        'appid': 1001,
        'type': 1,
        'plat': 4,
        'qrcode_txt': 'https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=${KugouCrypto.liteAppid}&',
        'srcappid': KugouCrypto.srcAppid,
      },
    );
    final data = res.body['data'];
    if (data is Map) {
      final key = (data['qrcode'] ?? '').toString().trim();
      if (key.isNotEmpty) {
        final rawImg = (data['qrcode_img'] ?? '').toString().trim();
        final b64 = rawImg.contains('base64,') ? rawImg.split('base64,').last.trim() : rawImg;
        return KugouQrSession(
          key: key,
          qrUrl: 'https://h5.kugou.com/apps/loginQRCode/html/index.html?qrcode=$key',
          rawBase64: b64,
        );
      }
    }
    return null;
  }

  Future<KugouQrPollResult> checkLoginQr(String key) async {
    final dev = await ensureDeviceIdentity();
    final res = await _request(
      baseUrl: 'https://login-user.kugou.com',
      path: '/v2/get_userinfo_qrcode',
      method: 'GET',
      encryptType: 'web',
      clearDefaultParams: false,
      params: {
        'plat': 4,
        'appid': KugouCrypto.liteAppid,
        'srcappid': KugouCrypto.srcAppid,
        'qrcode': key,
        'dev': dev.dev,
      },
    );
    final data = res.body['data'];
    if (data is Map) {
      return KugouQrPollResult(
        status: _toInt(data['status']) ?? 0,
        nickname: (data['nickname'] ?? '').toString(),
        avatarUrl: fixCoverUrl(_pickOrDeep(data['pic']?.toString() ?? '', data), 240),
        token: (data['token'] ?? '').toString(),
        userid: (data['userid'] ?? '').toString(),
      );
    }
    return const KugouQrPollResult(status: 0);
  }

  Future<({bool ok, String message})> sendSmsCode(String mobile) async {
    final res = await _request(
      baseUrl: 'http://login.user.kugou.com',
      path: '/v7/send_mobile_code',
      method: 'POST',
      jsonBody: {'businessid': 5, 'mobile': mobile.trim(), 'plat': 3},
    );
    final ok = res.body['status'] == 1;
    final msg = (res.body['data'] is Map ? res.body['data']['msg'] : null) ??
        res.body['error_msg'] ??
        (ok ? '验证码已发送' : '发送验证码失败，请稍后重试');
    return (ok: ok, message: '$msg');
  }

  Future<({AccountProfile? account, String message})> loginBySms(
    String mobile,
    String code,
  ) async {
    final dev = await ensureDeviceIdentity();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cleanMobile = mobile.trim();
    final enc = KugouCrypto.aesEncryptRandom({'mobile': cleanMobile, 'code': code.trim()});
    final maskedMobile = cleanMobile.length >= 11
        ? '${cleanMobile.substring(0, 2)}*****${cleanMobile.substring(10, 11)}'
        : cleanMobile;
    final t2 = KugouCrypto.aesEncryptFixed(
      '${dev.guid}|0f607264fc6318a92b9e13c65db7cd3c|${dev.mac}|${dev.dev}|$nowMs',
      key: KugouCrypto.liteT2Key,
      iv: KugouCrypto.liteT2Iv,
    );
    final t1 = KugouCrypto.aesEncryptFixed(
      '|$nowMs',
      key: KugouCrypto.liteT1Key,
      iv: KugouCrypto.liteT1Iv,
    );
    final dataMap = <String, dynamic>{
      'plat': 1,
      'support_multi': 1,
      't1': t1,
      't2': t2,
      'clienttime_ms': nowMs,
      'mobile': maskedMobile,
      'key': KugouCrypto.signParamsKey(nowMs),
      'pk': KugouCrypto.rsaEncryptRawHex({'clienttime_ms': nowMs, 'key': enc.key}).toUpperCase(),
      'params': enc.str,
      'dfid': dev.dfid.isNotEmpty && dev.dfid != '-' ? dev.dfid : KugouCrypto.randomString(24),
      'dev': dev.dev,
      'gitversion': '5f0b7c4',
    };

    final res = await _request(
      baseUrl: 'https://loginserviceretry.kugou.com',
      path: '/v7/login_by_verifycode',
      method: 'POST',
      jsonBody: dataMap,
      extraHeaders: {
        'support-calm': '1',
        'User-Agent': 'Android16-1070-11440-130-0-LOGIN-wifi',
      },
    );
    if (res.body['status'] == 1 && res.body['data'] is Map) {
      final d = Map<String, dynamic>.from(res.body['data'] as Map);
      if (d['secu_params'] is String && (d['secu_params'] as String).isNotEmpty) {
        final dec = KugouCrypto.aesDecryptHex(d['secu_params'] as String, enc.key);
        if (dec is Map) {
          d.addAll(Map<String, dynamic>.from(dec));
        } else if (dec is String) {
          d['token'] = dec;
        }
      }
      final uid = (d['userid'] ?? '').toString();
      final tok = (d['token'] ?? '').toString();
      if (uid.isNotEmpty && tok.isNotEmpty) {
        return (
          account: AccountProfile(
            userid: uid,
            token: tok,
            t1: (d['t1'] ?? '').toString(),
            nickname: (d['nickname'] ?? d['username'] ?? '弥音用户').toString(),
            avatarUrl: fixCoverUrl(_pickOrDeep((d['pic'] ?? '').toString(), d), 240),
            vipType: _toInt(d['vip_type']) ?? 0,
            vipToken: (d['vip_token'] ?? '').toString(),
          ),
          message: '登录成功',
        );
      }
    }
    return (
      account: null,
      message: (res.body['error_msg'] ?? res.body['msg'] ?? '验证码错误或已失效').toString(),
    );
  }

  Future<({AccountProfile? account, String message, bool isRiskControl})> loginByPassword(
    String username,
    String password,
  ) async {
    final dev = await ensureDeviceIdentity();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final enc = KugouCrypto.aesEncryptRandom({
      'pwd': password,
      'code': '',
      'clienttime_ms': nowMs,
    });
    final dataMap = <String, dynamic>{
      'plat': 1,
      'support_multi': 1,
      'clienttime_ms': nowMs,
      't1': '562a6f12a6e803453647d16a08f5f0c2ff7eee692cba2ab74cc4c8ab47fc467561a7c6b586ce7dc46a63613b246737c03a1dc8f8d162d8ce1d2c71893d19f1d4b797685a4c6d3d81341cbde65e488c4829a9b4d42ef2df470eb102979fa5adcdd9b4eecfea8b909ff7599abeb49867640f10c3c70fc444effca9d15db44a9a6c907731e2bb0f22cd9b3536380169995693e5f0e2424e3378097d3813186e3fe96bbe7023808a0981b4e2b6135a76faac',
      't2': '31c4daf4cf480169ccea1cb7d4a209295865a9d2b788510301694db229b87807469ea0d41b4d4b9173c2151da7294aeebfc9738df154bbdf11a4e117bb5dff6a3af8ce5ce333e681c1f29a44038f27567d58992eb81283e080778ac77db1400fdf49b7cf7e26be2e5af4da7830cc3be4',
      't3': 'MCwwLDAsMCwwLDAsMCwwLDA=',
      'dev': dev.dev,
      'username': username.trim(),
      'params': enc.str,
      'pk': KugouCrypto.rsaEncryptRawHex({'clienttime_ms': nowMs, 'key': enc.key}).toUpperCase(),
    };
    final res = await _request(
      path: '/v9/login_by_pwd',
      method: 'POST',
      jsonBody: dataMap,
      extraHeaders: {'x-router': 'login.user.kugou.com'},
    );
    final errCode = _toInt(res.body['error_code'] ?? res.body['err_code']) ?? 0;
    final msg = (res.body['error_msg'] ?? res.body['msg'] ?? '').toString();
    if (res.body['status'] == 1 && res.body['data'] is Map) {
      final d = Map<String, dynamic>.from(res.body['data'] as Map);
      if (d['secu_params'] is String && (d['secu_params'] as String).isNotEmpty) {
        final dec = KugouCrypto.aesDecryptHex(d['secu_params'] as String, enc.key);
        if (dec is Map) {
          d.addAll(Map<String, dynamic>.from(dec));
        } else if (dec is String) {
          d['token'] = dec;
        }
      }
      final uid = (d['userid'] ?? '').toString();
      final tok = (d['token'] ?? '').toString();
      if (uid.isNotEmpty && tok.isNotEmpty) {
        return (
          account: AccountProfile(
            userid: uid,
            token: tok,
            t1: (d['t1'] ?? '').toString(),
            nickname: (d['nickname'] ?? d['username'] ?? '弥音用户').toString(),
            avatarUrl: fixCoverUrl(_pickOrDeep((d['pic'] ?? '').toString(), d), 240),
            vipType: _toInt(d['vip_type']) ?? 0,
            vipToken: (d['vip_token'] ?? '').toString(),
          ),
          message: '登录成功',
          isRiskControl: false,
        );
      }
    }
    final isRisk = errCode == 20018 ||
        errCode == 20025 ||
        msg.contains('验证') ||
        msg.contains('安全') ||
        msg.contains('风险');
    return (
      account: null,
      message: msg.isNotEmpty ? msg : '账号或密码不正确',
      isRiskControl: isRisk,
    );
  }

  /// 3-step WeChat Open SDK QR Login (100% aligned with v2.9.1 login_wx_create / check / openplat).
  Future<KugouWxSession?> createWxLogin() async {
    try {
      const appid = KugouCrypto.wxLiteAppid;
      const secret = KugouCrypto.wxLiteSecret;
      final tokenRes = await _request(
        baseUrl: 'https://api.weixin.qq.com',
        path: '/cgi-bin/token',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'appid': appid,
          'secret': secret,
          'grant_type': 'client_credential',
        },
      );
      final accessToken = (tokenRes.body['access_token'] ?? '').toString();
      if (accessToken.isEmpty) return null;

      final ticketRes = await _request(
        baseUrl: 'https://api.weixin.qq.com',
        path: '/cgi-bin/ticket/getticket',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {'access_token': accessToken, 'type': 2},
      );
      final ticket = (ticketRes.body['ticket'] ?? '').toString();
      if (ticket.isEmpty) return null;

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final noncestr = KugouCrypto.md5Hex(KugouCrypto.randomString());
      final sig = KugouCrypto.sha1Hex(
        'appid=$appid&noncestr=$noncestr&sdk_ticket=$ticket&timestamp=$timestamp',
      );
      final qrRes = await _request(
        baseUrl: 'https://open.weixin.qq.com',
        path: '/connect/sdk/qrconnect',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'appid': appid,
          'noncestr': noncestr,
          'timestamp': timestamp,
          'scope': 'snsapi_userinfo',
          'signature': sig,
        },
      );
      final uuid = (qrRes.body['uuid'] ?? '').toString().trim();
      final qrObj = qrRes.body['qrcode'];
      final rawB64 = (qrObj is Map ? (qrObj['qrcodebase64'] ?? '') : '').toString().trim();
      if (uuid.isEmpty || rawB64.isEmpty) return null;
      return KugouWxSession(
        uuid: uuid,
        qrUrl: 'https://open.weixin.qq.com/connect/confirm?uuid=$uuid',
        rawBase64: rawB64,
      );
    } catch (_) {
      return null;
    }
  }

  Future<KugouWxPollResult> checkWxLogin(String uuid) async {
    try {
      final res = await _request(
        baseUrl: 'https://long.open.weixin.qq.com',
        path: '/connect/l/qrconnect',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {'f': 'json', 'uuid': uuid},
      );
      final code = _toInt(res.body['wx_errcode'] ?? res.body['status']) ?? 0;
      final wxCode = (res.body['wx_code'] ?? '').toString().trim();
      return KugouWxPollResult(errCode: code, wxCode: wxCode);
    } catch (_) {
      return const KugouWxPollResult(errCode: 0);
    }
  }

  Future<({AccountProfile? account, String message})> loginByOpenPlat(String wxCode) async {
    try {
      const appid = KugouCrypto.wxLiteAppid;
      const secret = KugouCrypto.wxLiteSecret;
      final oauthRes = await _request(
        baseUrl: 'https://api.weixin.qq.com',
        path: '/sns/oauth2/access_token',
        method: 'POST',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'secret': secret,
          'appid': appid,
          'code': wxCode,
          'grant_type': 'authorization_code',
        },
      );
      final accessToken = (oauthRes.body['access_token'] ?? '').toString();
      final openid = (oauthRes.body['openid'] ?? '').toString();
      if (accessToken.isEmpty || openid.isEmpty) {
        return (account: null, message: '微信授权凭证已失效，请重新登录');
      }

      final dev = await ensureDeviceIdentity();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final enc = KugouCrypto.aesEncryptRandom({'access_token': accessToken});
      final pk = KugouCrypto.rsaEncryptRawHex({'clienttime_ms': nowMs, 'key': enc.key}).toUpperCase();
      final t2 = KugouCrypto.aesEncryptFixed(
        '${dev.guid}|0f607264fc6318a92b9e13c65db7cd3c|${dev.mac}|${dev.dev}|$nowMs',
        key: KugouCrypto.liteT2Key,
        iv: KugouCrypto.liteT2Iv,
      );
      final t1 = KugouCrypto.aesEncryptFixed(
        '|$nowMs',
        key: KugouCrypto.liteT1Key,
        iv: KugouCrypto.liteT1Iv,
      );

      final res = await _request(
        path: '/v6/login_by_openplat',
        method: 'POST',
        jsonBody: {
          'dev': dev.dev,
          'force_login': 1,
          'partnerid': 36,
          'clienttime_ms': nowMs,
          't1': t1,
          't2': t2,
          't3': 'MCwwLDAsMCwwLDAsMCwwLDA=',
          'openid': openid,
          'params': enc.str,
          'pk': pk,
        },
        extraHeaders: {'x-router': 'login.user.kugou.com'},
      );
      if (res.body['status'] == 1 && res.body['data'] is Map) {
        final d = Map<String, dynamic>.from(res.body['data'] as Map);
        if (d['secu_params'] is String && (d['secu_params'] as String).isNotEmpty) {
          final dec = KugouCrypto.aesDecryptHex(d['secu_params'] as String, enc.key);
          if (dec is Map) {
            d.addAll(Map<String, dynamic>.from(dec));
          } else if (dec is String) {
            d['token'] = dec;
          }
        }
        final uid = (d['userid'] ?? '').toString();
        final tok = (d['token'] ?? '').toString();
        if (uid.isNotEmpty && tok.isNotEmpty) {
          return (
            account: AccountProfile(
              userid: uid,
              token: tok,
              t1: (d['t1'] ?? '').toString(),
              nickname: (d['nickname'] ?? d['username'] ?? '弥音用户').toString(),
              avatarUrl: fixCoverUrl(_pickOrDeep((d['pic'] ?? '').toString(), d), 240),
              vipType: _toInt(d['vip_type']) ?? 0,
              vipToken: (d['vip_token'] ?? '').toString(),
            ),
            message: '微信登录成功',
          );
        }
      }
      return (
        account: null,
        message: (res.body['error_msg'] ?? res.body['msg'] ?? '微信开放平台登录失败').toString(),
      );
    } catch (e) {
      return (account: null, message: '微信登录异常：$e');
    }
  }

  Future<List<String>> getSearchSuggest(String keywords) async {
    final kw = keywords.trim();
    if (kw.isEmpty) return const [];
    try {
      final res = await _request(
        path: '/v2/getSearchTip',
        method: 'GET',
        params: {
          'keyword': kw,
          'AlbumTipCount': 6,
          'CorrectTipCount': 6,
          'MVTipCount': 4,
          'MusicTipCount': 10,
          'radiotip': 1,
        },
        extraHeaders: {'x-router': 'searchtip.kugou.com'},
      );
      final data = res.body['data'];
      if (data is! List) return const [];
      final seen = <String>{};
      final out = <String>[];
      for (final g in data) {
        if (g is! Map || g['RecordDatas'] is! List) continue;
        for (final r in (g['RecordDatas'] as List)) {
          if (r is Map && r['HintInfo'] != null) {
            final s = r['HintInfo'].toString().trim();
            if (s.isNotEmpty && seen.add(s)) out.add(s);
          }
        }
      }
      return out.take(10).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<({bool ok, String message})> createPlaylist(String name, {bool isPrivate = false}) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return (ok: false, message: '请先登录酷狗账号');
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final res = await _request(
        path: '/cloudlist.service/v5/add_list',
        method: 'POST',
        params: {'last_time': nowSec, 'last_area': 'gztx', 'userid': uid, 'token': acc.token},
        jsonBody: {
          'userid': uid,
          'token': acc.token,
          'total_ver': 0,
          'name': name.trim(),
          'type': 0,
          'source': 1,
          'is_pri': isPrivate ? 1 : 0,
          'list_create_userid': 0,
          'list_create_listid': 0,
          'list_create_gid': '',
          'from_shupinmv': 0,
        },
      );
      final ok = res.body['status'] == 1 || res.body['error_code'] == 0;
      return (
        ok: ok,
        message: ok ? '已创建歌单「${name.trim()}」' : (res.body['error'] ?? res.body['msg'] ?? '创建失败').toString(),
      );
    } catch (_) {
      return (ok: false, message: '创建歌单失败');
    }
  }

  Future<bool> deletePlaylist(int listId) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return false;
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final aes = KugouCrypto.playlistAesEncrypt({
        'listid': listId,
        'total_ver': 0,
        'type': 1,
      });
      final p = KugouCrypto.rsaEncryptPkcs1Hex({
        'aes': aes.key,
        'uid': uid,
        'token': acc.token,
      }).toUpperCase();
      final res = await _request(
        path: '/v2/delete_list',
        method: 'POST',
        params: {
          'clienttime': nowSec,
          'key': KugouCrypto.signParamsKey('$nowSec'),
          'last_area': 'gztx',
          'last_time': nowSec,
          'p': p,
        },
        rawBody: aes.str,
        extraHeaders: {'x-router': 'cloudlist.service.kugou.com'},
        binaryResponse: true,
      );
      if (res.rawBytes != null && res.rawBytes!.isNotEmpty) {
        final dec = KugouCrypto.playlistAesDecrypt(
          base64Str: base64Encode(res.rawBytes!),
          key: aes.key,
        );
        return dec is Map && (dec['status'] == 1 || dec['error_code'] == 0);
      }
      return res.status == 200;
    } catch (_) {
      return false;
    }
  }

  Future<List<Song>> getCloudSongs({int page = 1, int pageSize = 50}) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return const [];
    final dev = await ensureDeviceIdentity();
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final aes = KugouCrypto.playlistAesEncrypt({
        'page': page,
        'pagesize': pageSize,
        'getkmr': 1,
      });
      final p = KugouCrypto.rsaEncryptPkcs1Hex({
        'aes': aes.key,
        'uid': uid,
        'token': acc.token,
      }, isLite: true).toUpperCase();
      final res = await _request(
        baseUrl: 'https://mcloudservice.kugou.com',
        path: '/v1/get_list',
        method: 'POST',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'clienttime': nowSec,
          'mid': dev.mid,
          'key': KugouCrypto.signParamsKey('$nowSec', appid: KugouCrypto.liteAppid, isLite: true),
          'clientver': KugouCrypto.liteClientver,
          'appid': KugouCrypto.liteAppid,
          'p': p,
        },
        rawBytesBody: base64Decode(aes.str),
        binaryResponse: true,
      );
      if (res.rawBytes == null || res.rawBytes!.isEmpty) return const [];
      final dec = KugouCrypto.playlistAesDecrypt(
        base64Str: base64Encode(res.rawBytes!),
        key: aes.key,
      );
      if (dec is! Map) return const [];
      final data = dec['data'] is Map ? dec['data'] as Map : dec;
      final list = data['list'] ?? data['info'];
      if (list is! List) return const [];
      return list.whereType<Map>().map((raw) {
        final m = Map<String, dynamic>.from(raw);
        final base = normalizeSong({
          ...m,
          'songname': m['name'] ?? m['songname'] ?? m['filename'] ?? '云盘音轨',
          'singername': m['singer'] ?? m['singername'] ?? m['author_name'] ?? '我的云盘',
        });
        return Song(
          id: base.id,
          hash: base.hash,
          title: base.title,
          artist: base.artist,
          album: base.album.isNotEmpty ? base.album : '音乐云盘',
          durationSec: base.durationSec,
          coverUrl: base.coverUrl,
          hash320: base.hash320,
          hashFlac: base.hashFlac,
          hashHigh: base.hashHigh,
          mixSongId: base.mixSongId,
          fileId: base.fileId,
          isCloud: true,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<ResolvedPlayStream?> getCloudSongUrl(Song song) async {
    if (song.hash.isEmpty) return null;
    try {
      final h = song.hash.toLowerCase();
      final res = await _request(
        path: '/bsstrackercdngz/v2/query_musicclound_url',
        method: 'GET',
        params: {
          'hash': h,
          'ssa_flag': 'is_fromtrack',
          'version': '20102',
          'ssl': 0,
          'album_audio_id': song.mixSongId ?? 0,
          'pid': 20026,
          'audio_id': song.mixSongId ?? 0,
          'kv_id': 2,
          'key': KugouCrypto.signCloudKey(h),
          'bucket': 'musicclound',
          'name': song.title,
          'with_res_tag': 0,
        },
      );
      final urls = _extractUrls(res.body);
      if (urls.isNotEmpty) {
        return ResolvedPlayStream(url: urls.first, quality: AudioQuality.flac);
      }
    } catch (_) {}
    return null;
  }

  Future<List<ArtistSummary>> getFollowedArtists() async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return const [];
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final res = await _request(
        path: '/v4/follow_list',
        method: 'POST',
        params: {'plat': 1},
        jsonBody: {
          'merge': 2,
          'need_iden_type': 1,
          'ext_params': 'k_pic,jumptype,singerid,score',
          'userid': acc.userid,
          'type': 0,
          'id_type': 0,
          'p': KugouCrypto.rsaEncryptRawHex({
            'clienttime': nowSec,
            'token': acc.token,
          }).toUpperCase(),
        },
        extraHeaders: {'x-router': 'relationuser.kugou.com'},
      );
      final data = res.body['data'];
      final list = data is Map ? (data['lists'] ?? data['list']) : null;
      if (list is! List) return const [];
      return list.whereType<Map>().map((raw) {
        final sid = (raw['singerid'] ?? raw['author_id'] ?? raw['userid'] ?? '').toString();
        return ArtistSummary(
          authorId: sid,
          name: (raw['nickname'] ?? raw['author_name'] ?? raw['name'] ?? '').toString(),
          avatarUrl: fixCoverUrl(_pickOrDeep((raw['pic'] ?? raw['k_pic'] ?? '').toString(), raw), 240),
          songCount: _toInt(raw['song_count'] ?? raw['songcount']) ?? 0,
          albumCount: _toInt(raw['album_count'] ?? raw['albumcount']) ?? 0,
        );
      }).where((a) => a.authorId.isNotEmpty && a.name.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Song>> getFollowArtistsNewSongs({int pageSize = 24}) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return const [];
    try {
      final res = await _request(
        path: '/feed/v1/follow/newsong_album_list',
        method: 'POST',
        params: {'last_album_id': 0, 'page_size': pageSize, 'opt_sort': 1},
        jsonBody: {'last_album_id': 0},
      );
      final data = res.body['data'];
      final groups = data is Map ? (data['lists'] ?? data['info']) : (data is List ? data : null);
      if (groups is! List) return const [];
      final out = <Song>[];
      final seen = <String>{};
      for (final entry in groups) {
        if (entry is! Map) continue;
        final nested = entry['songs'];
        if (nested is List) {
          for (final s in nested) {
            if (s is! Map) continue;
            final song = normalizeSong(Map<String, dynamic>.from(s));
            if (song.hash.isNotEmpty && seen.add(song.hash.toLowerCase())) {
              out.add(song);
            }
          }
        } else {
          final song = normalizeSong(Map<String, dynamic>.from(entry));
          if (song.hash.isNotEmpty && seen.add(song.hash.toLowerCase())) {
            out.add(song);
          }
        }
        if (out.length >= pageSize) break;
      }
      return out.take(pageSize).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<LoginDeviceItem>> getLoginDevices() async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return const [];
    final dev = await ensureDeviceIdentity();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    try {
      final enc = KugouCrypto.aesEncryptRandom({'token': acc.token});
      final pk = KugouCrypto.rsaEncryptRawHex({'clienttime_ms': nowMs, 'key': enc.key}).toUpperCase();
      final res = await _request(
        baseUrl: 'https://userinfoservice.kugou.com',
        path: '/v2/get_dev',
        method: 'POST',
        jsonBody: {
          'plat': 1,
          'userid': int.tryParse(acc.userid) ?? 0,
          'clienttime_ms': nowMs,
          'pk': pk,
          'params': enc.str,
        },
      );
      final data = res.body['data'];
      final rawList = data is Map ? (data['li'] ?? data['list'] ?? data['devices']) : null;
      if (rawList is! List) return const [];
      final out = <LoginDeviceItem>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final m = (item['mid'] ?? '').toString().trim();
        final mt = (item['mt'] ?? '').toString().trim();
        final isCur = (m.isNotEmpty && m == dev.mid) || (mt.isNotEmpty && mt == dev.dfid);
        final ts = _toInt(item['t'] ?? item['last_time'] ?? item['login_time']) ?? 0;
        var timeStr = '';
        if (ts > 1000000000) {
          final dt = DateTime.fromMillisecondsSinceEpoch(ts > 100000000000 ? ts : ts * 1000);
          timeStr = '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
        }
        out.add(
          LoginDeviceItem(
            mid: m,
            name: (item['dev_name'] ?? item['device'] ?? item['model'] ?? '酷狗设备').toString().trim(),
            app: (item['app'] ?? item['app_name'] ?? '酷狗音乐').toString().trim(),
            location: (item['loc'] ?? item['location'] ?? '').toString().trim(),
            loginType: (item['login_type'] ?? '').toString().trim(),
            lastTime: timeStr,
            tokenTag: (item['t'] ?? '').toString(),
            appId: (item['appid'] ?? '').toString(),
            clientVer: (item['clientver'] ?? '').toString(),
            isCurrent: isCur,
          ),
        );
      }
      out.sort((a, b) => (b.isCurrent ? 1 : 0).compareTo(a.isCurrent ? 1 : 0));
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<({bool ok, String message})> kickLoginDevice(LoginDeviceItem target) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return (ok: false, message: '请先登录');
    final dev = await ensureDeviceIdentity();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    try {
      final encToken = 'h5${KugouCrypto.rsaEncryptRawHex('moc.uoguk.59::${acc.token}').toUpperCase()}';
      final paramsMap = <String, dynamic>{
        'appid': KugouCrypto.liteAppid,
        'clientver': KugouCrypto.liteClientver,
        'clienttime': nowMs,
        'mid': dev.mid,
        'uuid': '-',
        'dfid': dev.dfid.isNotEmpty ? dev.dfid : '-',
        'plat': 1,
        'userid': int.tryParse(acc.userid) ?? 0,
        'token': encToken,
        'srcappid': KugouCrypto.srcAppid,
        't_mid': target.mid.isNotEmpty ? target.mid : dev.mid,
        't': target.tokenTag,
        't_appid': target.appId.isNotEmpty ? target.appId : KugouCrypto.liteAppid,
        't_clientver': target.clientVer.isNotEmpty ? target.clientVer : KugouCrypto.liteClientver,
      };
      paramsMap['signature'] = KugouCrypto.signatureWebParams(paramsMap);
      final res = await _request(
        path: '/loginservice/v1/dev_logout',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: paramsMap,
      );
      final ok = _toInt(res.body['status']) == 1 || _toInt(res.body['error_code']) == 0;
      return (ok: ok, message: ok ? '已下线该设备' : (res.body['error'] ?? res.body['msg'] ?? '下线失败').toString());
    } catch (_) {
      return (ok: false, message: '下线设备失败');
    }
  }

  Future<Map<String, dynamic>> claimDayVip(String receiveDay) async {
    final res = await _request(
      path: '/youth/v1/recharge/receive_vip_listen_song',
      method: 'POST',
      params: {'source_id': '90139', 'receive_day': receiveDay},
      extraHeaders: {'Content-Type': 'application/x-www-form-urlencoded'},
    );
    return res.body;
  }

  Future<Map<String, dynamic>> upgradeDayVip() async {
    final uid = int.tryParse(_activeAccount?.userid ?? '0') ?? 0;
    final res = await _request(
      path: '/youth/v1/listen_song/upgrade_vip_reward',
      method: 'POST',
      params: {'kugouid': uid, 'ad_type': 1},
    );
    return res.body;
  }

  Future<Map<String, dynamic>> claimConceptAd() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final res = await _request(
      path: '/youth/v1/ad/play_report',
      method: 'POST',
      jsonBody: {
        'ad_id': 12307537187,
        'play_end': nowMs,
        'play_start': nowMs - 30000,
      },
    );
    return res.body;
  }

  Future<AccountProfile?> enrichAccountProfile(AccountProfile acc) async {
    try {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final pk = KugouCrypto.rsaEncryptRawHex({
        'token': acc.token,
        'clienttime': nowSec,
      }).toUpperCase();
      final detailRes = await _request(
        path: '/v3/get_my_info',
        method: 'POST',
        params: {'plat': 1},
        jsonBody: {
          'visit_time': nowSec,
          'usertype': 1,
          'p': pk,
          'userid': int.tryParse(acc.userid) ?? 0,
        },
        extraHeaders: {'x-router': 'usercenter.kugou.com'},
        authOverride: acc,
      );
      var updated = acc;
      final d = detailRes.body['data'];
      if (d is Map) {
        final nick = (d['nickname'] ?? d['username'] ?? '').toString().trim();
        final pic = fixCoverUrl((d['pic'] ?? '').toString(), 240);
        updated = updated.copyWith(
          nickname: nick.isNotEmpty ? nick : null,
          avatarUrl: pic.isNotEmpty ? pic : null,
          vipType: _toInt(d['vip_type']),
          listenDurationMin: _toInt(d['duration']),
          registerTime: _toInt(d['rtime'] ?? d['reg_time']),
          pGrade: _toInt(d['p_grade']),
          gender: _toInt(d['gender']),
          province: (d['province'] ?? '').toString().trim(),
          city: (d['city'] ?? '').toString().trim(),
          friends: _toInt(d['friends']),
          follows: _toInt(d['follows']),
          fans: _toInt(d['fans']),
          visitors: _toInt(d['n_visitors'] ?? d['visitors']),
        );
      }

      final vipRes = await _request(
        baseUrl: 'https://kugouvip.kugou.com',
        path: '/v1/get_union_vip',
        method: 'GET',
        params: {'busi_type': 'concept'},
        authOverride: updated,
      );
      final vd = vipRes.body['data'];
      if (vd is Map) {
        final isVip = _toInt(vd['is_vip']) ?? 0;
        final busiList = vd['busi_vip'];
        var exp = '';
        if (busiList is List) {
          for (final item in busiList) {
            if (item is Map && (_toInt(item['is_vip']) == 1 || item['vip_end_time'] != null)) {
              final endTime = (item['vip_end_time'] ?? '').toString().trim();
              if (endTime.isNotEmpty && !endTime.startsWith('1970')) {
                exp = endTime.split(' ').first;
                break;
              }
            }
          }
        }
        updated = updated.copyWith(
          vipType: isVip > 0 ? 6 : updated.vipType,
          vipExpireText: exp,
        );
      }
      return updated;
    } catch (_) {
      return acc;
    }
  }

  // ==================== DISCOVERY & LIBRARY ====================

  Future<List<Song>> getEverydayRecommend() async {
    final res = await _request(
      path: '/everyday_song_recommend',
      method: 'POST',
      params: {'platform': 'android'},
      extraHeaders: {'x-router': 'everydayrec.service.kugou.com'},
    );
    final data = res.body['data'];
    final list = data is Map ? (data['song_list'] ?? data['list']) : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
  }

  Future<List<Song>> getPersonalFm({
    String mode = 'normal',
    int songPoolId = 0,
  }) async {
    final dev = await ensureDeviceIdentity();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final acc = _activeAccount;
    final dataMap = <String, dynamic>{
      'appid': KugouCrypto.liteAppid,
      'clienttime': nowMs,
      'mid': dev.mid,
      'action': 'play',
      'recommend_source_locked': 0,
      'song_pool_id': songPoolId.clamp(0, 2),
      'callerid': 0,
      'm_type': 1,
      'platform': 'ios',
      'area_code': 1,
      'remain_songcnt': 0,
      'clientver': KugouCrypto.liteClientver,
      'is_overplay': 0,
      'mode': mode,
      'fakem': 'ca981cfc583a4c37f28d2d49000013c16a0a',
      'key': KugouCrypto.signParamsKey(nowMs),
    };
    if (acc != null && acc.isLoggedIn) {
      final uid = int.tryParse(acc.userid) ?? 0;
      if (uid > 0) {
        dataMap['userid'] = uid;
        dataMap['kguid'] = uid;
      }
      dataMap['token'] = acc.token;
      if (acc.vipType > 0) dataMap['vip_type'] = acc.vipType;
    }
    final res = await _request(
      path: '/v2/personal_recommend',
      method: 'POST',
      jsonBody: dataMap,
      extraHeaders: {'x-router': 'persnfm.service.kugou.com'},
    );
    final data = res.body['data'];
    final list = data is Map ? (data['song_list'] ?? data['songs']) : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
  }

  Future<List<RankChartSummary>> getRankList() async {
    final res = await _request(
      path: '/ocean/v6/rank/list',
      method: 'GET',
      params: {'plat': 2, 'withsong': 1, 'parentid': 0},
    );
    final data = res.body['data'];
    final list = data is Map ? data['info'] : null;
    if (list is! List) return const [];
    final out = <RankChartSummary>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = _toInt(raw['rankid']) ?? 0;
      final name = (raw['rankname'] ?? '').toString().trim();
      if (id == 0 || name.isEmpty) continue;
      final previews = <String>[];
      final sList = raw['songinfo'];
      if (sList is List) {
        for (final s in sList.take(3)) {
          if (s is Map && s['songname'] != null) {
            final clean = stripAudioExtension(s['songname'].toString().trim());
            if (clean.isNotEmpty) previews.add(clean);
          }
        }
      }
      final rawZone = (raw['classify_name'] ?? raw['zone'] ?? '').toString().trim();
      final zone = rawZone.isNotEmpty
          ? rawZone
          : _inferRankZone(name);
      out.add(
        RankChartSummary(
          rankId: id,
          name: name,
          intro: (raw['intro'] ?? '').toString().trim(),
          updateFrequency: (raw['update_frequency'] ?? '').toString().trim(),
          coverUrl: fixCoverUrl(_pickOrDeep((raw['imgurl'] ?? raw['banner7url'] ?? raw['album_img_9'] ?? '').toString(), raw), 400),
          zone: zone,
          previewSongs: previews,
        ),
      );
    }
    return out;
  }

  static String _inferRankZone(String name) {
    if (name.contains('TOP500') || name.contains('飙升') || name.contains('热歌') || name.contains('新歌') || name.contains('流行')) {
      return '热门榜';
    }
    if (name.contains('欧美') || name.contains('韩国') || name.contains('日本') || name.contains('Billboard') || name.contains('UK') || name.contains('全球') || name.contains('Oricon')) {
      return '全球榜';
    }
    if (name.contains('香港') || name.contains('台湾') || name.contains('粤语') || name.contains('华语') || name.contains('内地')) {
      return '地区榜';
    }
    if (name.contains('电音') || name.contains('说唱') || name.contains('摇滚') || name.contains('民谣') || name.contains('古风') || name.contains('ACG') || name.contains('DJ')) {
      return '曲风榜';
    }
    return '特色榜';
  }

  Future<List<Song>> getRankSongs(int rankId, {int page = 1, int pageSize = 40}) async {
    final res = await _request(
      path: '/openapi/kmr/v2/rank/audio',
      method: 'POST',
      jsonBody: {
        'show_portrait_mv': 1,
        'show_type_total': 1,
        'filter_original_remarks': 1,
        'area_code': 1,
        'pagesize': pageSize,
        'rank_cid': 0,
        'type': 1,
        'page': page,
        'rank_id': rankId,
      },
      extraHeaders: {'kg-tid': '369'},
    );
    final data = res.body['data'];
    final list = data is Map ? (data['songlist'] ?? data['info']) : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
  }

  Future<List<Song>> getNewSongs({int page = 1, int pageSize = 24, int type = 21608}) async {
    final uid = int.tryParse(_activeAccount?.userid ?? '0') ?? 0;
    final res = await _request(
      path: '/musicadservice/container/v1/newsong_publish',
      method: 'POST',
      jsonBody: {
        'rank_id': type,
        'userid': uid,
        'page': page,
        'pagesize': pageSize,
        'tags': const [],
      },
    );
    final data = res.body['data'];
    final list = data is List
        ? data
        : (data is Map ? (data['song_list'] ?? data['list'] ?? data['info']) : null);
    if (list is List) {
      final parsed = list
          .whereType<Map>()
          .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
          .where((s) => s.hash.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty) return parsed;
    }
    // Fallback to area rank chart
    final fallbackRank = switch (type) {
      21609 => 31310, // 欧美新歌
      21610 => 31312, // 日本新歌
      21611 => 31311, // 韩国新歌
      _ => 31308, // 华语新歌
    };
    return getRankSongs(fallbackRank, page: page, pageSize: pageSize);
  }

  /// KuGou Curated Category Playlists (`/v2/special_recommend`) for Discover Secondary Page.
  Future<List<PlaylistSummary>> getCategoryPlaylists({
    int categoryId = 0,
    int page = 1,
    int pageSize = 24,
  }) async {
    try {
      final dev = await ensureDeviceIdentity();
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final res = await _request(
        path: '/v2/special_recommend',
        method: 'POST',
        jsonBody: {
          'appid': KugouCrypto.liteAppid,
          'mid': dev.mid,
          'clientver': KugouCrypto.liteClientver,
          'platform': 'android',
          'clienttime': '$nowSec',
          'userid': int.tryParse(_activeAccount?.userid ?? '0') ?? 0,
          'module_id': 1,
          'page': page,
          'pagesize': pageSize,
          'key': KugouCrypto.signParamsKey('$nowSec'),
          'special_recommend': {
            'withtag': 1,
            'withsong': 1,
            'sort': 1,
            'ugc': 1,
            'is_selected': 0,
            'withrecommend': 1,
            'area_code': 1,
            'categoryid': categoryId,
          },
          'req_multi': 1,
          'retrun_min': 5,
          'return_special_falg': 1,
        },
        extraHeaders: {'x-router': 'specialrec.service.kugou.com'},
      );
      final data = res.body['data'];
      final rawList = data is Map ? (data['special_list'] ?? data['list'] ?? data['info']) : null;
      if (rawList is! List) return const [];
      final out = <PlaylistSummary>[];
      for (final raw in rawList.whereType<Map>()) {
        final gid = (raw['global_collection_id'] ?? raw['gid'] ?? '').toString().trim();
        final name = _stripHtml((raw['specialname'] ?? raw['name'] ?? '').toString());
        if (gid.isEmpty || name.isEmpty) continue;
        out.add(
          PlaylistSummary(
            id: gid,
            globalCollectionId: gid,
            name: name,
            coverUrl: fixCoverUrl(_pickOrDeep((raw['imgurl'] ?? raw['flexible_cover'] ?? raw['img'] ?? '').toString(), raw), 400),
            songCount: _toInt(raw['songcount'] ?? raw['song_count']) ?? 0,
            creator: (raw['nickname'] ?? raw['username'] ?? '酷狗精选').toString(),
            intro: (raw['intro'] ?? '').toString().trim(),
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Real KuGou Style FM Station Playback (`/v1/app_song_list_offset`).
  Future<List<Song>> getFmStationSongs(
    String fmId, {
    int fmType = 2,
    int size = 20,
  }) async {
    if (fmId.trim().isEmpty) return const [];
    try {
      final dev = await ensureDeviceIdentity();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final uid = int.tryParse(_activeAccount?.userid ?? '0') ?? 0;
      final res = await _request(
        path: '/v1/app_song_list_offset',
        method: 'POST',
        jsonBody: {
          'appid': KugouCrypto.liteAppid,
          'area_code': 1,
          'clienttime': nowMs,
          'clientver': KugouCrypto.liteClientver,
          'data': [
            {
              'fmid': fmId.trim(),
              'fmtype': fmType,
              'offset': -1,
              'size': size,
              'singername': '',
            },
          ],
          'get_tracker': 1,
          'key': KugouCrypto.signParamsKey(nowMs),
          'mid': dev.mid,
          'uid': uid,
        },
        extraHeaders: {
          'x-router': 'fm.service.kugou.com',
          'Content-Type': 'application/json',
        },
      );
      final data = res.body['data'];
      final List<dynamic> rawSongs = [];
      if (data is List) {
        for (final group in data) {
          if (group is Map && group['songs'] is List) {
            rawSongs.addAll(group['songs'] as List);
          } else if (group is Map) {
            rawSongs.add(group);
          }
        }
      } else if (data is Map && data['songs'] is List) {
        rawSongs.addAll(data['songs'] as List);
      }
      return rawSongs
          .whereType<Map>()
          .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
          .where((s) => s.hash.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<PlaylistSummary>> getUserPlaylists() async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return const [];
    final uidNum = int.tryParse(acc.userid) ?? 0;

    List<PlaylistSummary> parseInfo(Map<String, dynamic> body) {
      final data = body['data'];
      final info = data is Map ? data['info'] : null;
      if (info is! List) return const [];
      final out = <PlaylistSummary>[];
      for (final raw in info) {
        if (raw is! Map) continue;
        if (_toInt(raw['is_drop']) == 1) continue;
        final name = (raw['name'] ?? '').toString().trim();
        final listId = _toInt(raw['listid']);
        final rawGid = (raw['global_collection_id'] ?? '').toString().trim();
        final createGid = (raw['list_create_gid'] ?? '').toString().trim();
        if (name.isEmpty || (rawGid.isEmpty && createGid.isEmpty && listId == null)) continue;

        final isDefault = name == '我喜欢' || listId == 2 || _toInt(raw['is_def']) == 2;
        final createUid = (raw['list_create_userid'] ?? '').toString().trim();
        final listType = _toInt(raw['type']) ?? 0;
        final isCollected = !isDefault &&
            ((createUid.isNotEmpty && createUid != '0' && createUid != acc.userid) || listType == 1);
        final effectiveGid = isCollected && createGid.isNotEmpty
            ? createGid
            : (rawGid.isNotEmpty ? rawGid : createGid);

        out.add(
          PlaylistSummary(
            id: listId != null ? '$listId' : effectiveGid,
            name: name,
            globalCollectionId: effectiveGid,
            listId: listId,
            coverUrl: fixCoverUrl(_pickOrDeep((raw['pic'] ?? raw['img'] ?? '').toString(), raw), 400),
            songCount: _toInt(raw['count']) ?? 0,
            creator: (raw['list_create_username'] ?? acc.nickname).toString(),
            intro: (raw['intro'] ?? '').toString().trim(),
            isFavorite: isDefault,
            isCollected: isCollected,
            isPrivate: _toInt(raw['is_pri']) == 1,
            createGid: createGid,
            totalVer: _toInt(raw['ver'] ?? raw['total_ver'] ?? raw['per_num']) ?? 0,
          ),
        );
      }
      return out;
    }

    Future<KugouResponse> fetchPage(int pageSize) => _request(
      path: '/v7/get_all_list',
      method: 'POST',
      params: {'plat': 1, 'userid': uidNum, 'token': acc.token},
      jsonBody: {
        'userid': acc.userid,
        'token': acc.token,
        'total_ver': 979,
        'type': 2,
        'page': 1,
        'pagesize': pageSize,
      },
      extraHeaders: {'x-router': 'cloudlist.service.kugou.com'},
    );

    final dev = await ensureDeviceIdentity();
    if (dev.dfid == '-' || dev.dfid.isEmpty) {
      await forceRefreshDfid();
    }

    var res = await fetchPage(100);
    var parsed = parseInfo(res.body);
    if (parsed.isNotEmpty) return parsed;

    // Some KuGou accounts reject large pagesize=100; retry official pagesize=30
    res = await fetchPage(30);
    parsed = parseInfo(res.body);
    if (parsed.isNotEmpty) return parsed;

    // Self-heal dfid once if cloudlist returned 20028 / empty
    await forceRefreshDfid();
    res = await fetchPage(30);
    return parseInfo(res.body);
  }

  Future<({List<Song> songs, int total, bool hasMore})> getPlaylistTracksPaged(
    String globalCollectionId, {
    int? listId,
    bool isOwner = true,
    int page = 1,
    int pageSize = 100,
    int? beginIdx,
  }) async {
    final acc = _activeAccount;
    if (listId != null && isOwner && acc != null && acc.isLoggedIn) {
      try {
        final v3Res = await _request(
          path: '/v4/get_list_all_file_v3',
          method: 'POST',
          jsonBody: {
            'listid': listId,
            'userid': acc.userid,
            'type': 0,
            'page': page,
            'pagesize': pageSize,
            'area_code': 1,
            'allplatform': 1,
            'show_cover': 1,
            'token': acc.token,
          },
          extraHeaders: {'x-router': 'cloudlist.service.kugou.com'},
        );
        final v3Data = v3Res.body['data'];
        final v3List = v3Data is Map ? (v3Data['songs'] ?? v3Data['info']) : null;
        final total = v3Data is Map ? (_toInt(v3Data['count'] ?? v3Data['total']) ?? 0) : 0;
        if (v3List is List && (v3List.isNotEmpty || page > 1)) {
          final songs = v3List
              .whereType<Map>()
              .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
              .where((s) => s.hash.isNotEmpty)
              .toList();
          // Never assume server honoured full pageSize; allow pagination whenever songs arrived
          final hasMore = songs.isNotEmpty &&
              (total > 0 ? (page - 1) * songs.length + songs.length < total : songs.length >= 20);
          return (songs: songs, total: total > 0 ? total : songs.length, hasMore: hasMore);
        }
      } catch (_) {}
    }

    if (globalCollectionId.trim().isEmpty) {
      return (songs: const <Song>[], total: 0, hasMore: false);
    }
    final res = await _request(
      path: '/pubsongs/v2/get_other_list_file_nofilt',
      method: 'GET',
      params: {
        'area_code': 1,
        'begin_idx': beginIdx ?? (page - 1) * pageSize,
        'plat': 1,
        'type': 1,
        'mode': 1,
        'personal_switch': 1,
        'extend_fields': 'abtags,hot_cmt,popularization',
        'pagesize': pageSize,
        'global_collection_id': globalCollectionId,
      },
    );
    final data = res.body['data'];
    final list = data is Map ? (data['songs'] ?? data['info']) : null;
    final total = data is Map ? (_toInt(data['count'] ?? data['total']) ?? 0) : 0;
    if (list is! List) return (songs: const <Song>[], total: total, hasMore: false);
    final songs = list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
    final fetchedCursor = (beginIdx ?? (page - 1) * pageSize) + songs.length;
    final hasMore = songs.isNotEmpty &&
        (total > 0 ? fetchedCursor < total : songs.length >= 20);
    return (songs: songs, total: total > 0 ? total : songs.length, hasMore: hasMore);
  }

  /// Full multi-page playlist loader matching v2.9.1 `fetchAllPlaylistTracks` (up to 6,000+ songs!).
  /// Uses `pageSize = 100` (matching KuGou's real server page cap) and tracks exact cursor so
  /// 1,500+ Favorites NEVER skip songs or stop halfway!
  Future<({List<Song> songs, int total})> fetchAllPlaylistTracks({
    required String globalCollectionId,
    int? listId,
    bool isOwner = true,
    int expectedCount = 0,
    int maxPages = 60,
    void Function(List<Song> accumulated, int total, bool done)? onProgress,
  }) async {
    const pageSize = 100;
    final accumulated = <Song>[];
    final seen = <String>{};
    var total = expectedCount;

    for (var page = 1; page <= maxPages; page++) {
      final res = await getPlaylistTracksPaged(
        globalCollectionId,
        listId: listId,
        isOwner: isOwner,
        page: page,
        pageSize: pageSize,
        beginIdx: accumulated.length,
      );
      if (res.total > total) total = res.total;
      var added = 0;
      for (final s in res.songs) {
        final key = s.fileId != null
            ? 'f:${s.fileId}'
            : (s.hash.isNotEmpty ? 'h:${s.hash.toLowerCase()}' : 'i:${s.id}:${s.title}');
        if (!seen.add(key)) continue;
        accumulated.add(s);
        added++;
      }
      final reachedTotal = total > 0 && accumulated.length >= total;
      final done = res.songs.isEmpty ||
          added == 0 ||
          reachedTotal ||
          (!res.hasMore && total == 0) ||
          page == maxPages;
      onProgress?.call(List<Song>.unmodifiable(accumulated), math.max(total, accumulated.length), done);
      if (done) break;
    }
    return (songs: accumulated, total: math.max(total, accumulated.length));
  }

  /// Sorts playlist tracks cleanly, matching v2.9.1 `sortPlaylistSongs`.
  /// KuGou's v3 cloud endpoint returns "我喜欢" oldest-first; `newest` puts latest-liked first!
  static List<Song> sortPlaylistSongs(List<Song> songs, PlaylistSortMode mode) {
    if (songs.length <= 1 || mode == PlaylistSortMode.defaultOrder) {
      return List<Song>.from(songs);
    }
    if (mode == PlaylistSortMode.title) {
      final copy = List<Song>.from(songs);
      copy.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      return copy;
    }
    if (mode == PlaylistSortMode.artist) {
      final copy = List<Song>.from(songs);
      copy.sort((a, b) {
        final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
        return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
      return copy;
    }
    final withAdded = songs.where((s) => (s.addedAt ?? 0) > 0).length;
    final withFileId = songs.where((s) => (s.fileId ?? 0) > 0).length;
    final indexed = [for (var i = 0; i < songs.length; i++) (song: songs[i], idx: i)];
    final desc = mode == PlaylistSortMode.newest;
    if (withAdded >= math.max(2, songs.length ~/ 2)) {
      indexed.sort((a, b) {
        final diff = (a.song.addedAt ?? 0) - (b.song.addedAt ?? 0);
        if (diff != 0) return desc ? -diff : diff;
        return desc ? b.idx - a.idx : a.idx - b.idx;
      });
      return indexed.map((e) => e.song).toList();
    }
    if (withFileId >= math.max(2, songs.length ~/ 2)) {
      indexed.sort((a, b) {
        final diff = (a.song.fileId ?? 0) - (b.song.fileId ?? 0);
        if (diff != 0) return desc ? -diff : diff;
        return desc ? b.idx - a.idx : a.idx - b.idx;
      });
      return indexed.map((e) => e.song).toList();
    }
    return desc ? songs.reversed.toList() : List<Song>.from(songs);
  }

  Future<List<Song>> getPlaylistTracks(
    String globalCollectionId, {
    int? listId,
    bool isOwner = true,
    int page = 1,
    int pageSize = 200,
  }) async {
    final res = await getPlaylistTracksPaged(
      globalCollectionId,
      listId: listId,
      isOwner: isOwner,
      page: page,
      pageSize: pageSize,
    );
    return res.songs;
  }

  Future<({bool ok, String message})> updatePlaylist({
    required int listId,
    String? name,
    String? intro,
  }) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return (ok: false, message: '请先登录酷狗账号');
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final aes = KugouCrypto.playlistAesEncrypt({
        'total_ver': 0,
        'listid': listId,
        'type': 0,
        'sort': 0,
        'tags': '',
        'intro': intro ?? '',
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      });
      final p = KugouCrypto.rsaEncryptPkcs1Hex({
        'aes': aes.key,
        'uid': uid,
        'token': acc.token,
      }).toUpperCase();
      final res = await _request(
        path: '/v1/modify_list',
        method: 'POST',
        params: {
          'clienttime': nowSec,
          'key': KugouCrypto.signParamsKey('$nowSec'),
          'last_area': 'gztx',
          'last_time': nowSec,
          'p': p,
        },
        rawBody: aes.str,
        extraHeaders: {'x-router': 'cloudlist.service.kugou.com'},
      );
      final ok = res.body['status'] == 1 || res.body['error_code'] == 0 || res.status == 200;
      return (ok: ok, message: ok ? '歌单信息已更新' : (res.body['error'] ?? '修改失败').toString());
    } catch (_) {
      return (ok: false, message: '修改歌单异常');
    }
  }

  Future<({bool ok, String message})> collectPlaylist(PlaylistSummary playlist) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return (ok: false, message: '请先登录酷狗账号');
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final res = await _request(
        path: '/cloudlist.service/v5/add_list',
        method: 'POST',
        params: {'last_time': nowSec, 'last_area': 'gztx', 'userid': uid, 'token': acc.token},
        jsonBody: {
          'userid': uid,
          'token': acc.token,
          'total_ver': 0,
          'name': playlist.name,
          'type': 1,
          'source': 2,
          'is_pri': 0,
          'list_create_userid': 0,
          'list_create_listid': playlist.listId ?? 0,
          'list_create_gid': playlist.globalCollectionId,
          'from_shupinmv': 0,
        },
      );
      final ok = res.body['status'] == 1 || res.body['error_code'] == 0;
      return (ok: ok, message: ok ? '已收藏到我的歌单' : (res.body['error'] ?? '收藏失败').toString());
    } catch (_) {
      return (ok: false, message: '收藏歌单失败');
    }
  }

  Future<bool> deleteCloudSongs(List<int> fileIds) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn || fileIds.isEmpty) return false;
    final dev = await ensureDeviceIdentity();
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final aes = KugouCrypto.playlistAesEncrypt({
        'data': [
          for (final fid in fileIds) {'fileid': fid},
        ],
      });
      final p = KugouCrypto.rsaEncryptPkcs1Hex({
        'aes': aes.key,
        'uid': uid,
        'token': acc.token,
      }, isLite: true).toUpperCase();
      final uri = Uri.https('mcloudservice.kugou.com', '/v1/del_files', {
        'clienttime': '$nowSec',
        'mid': dev.mid,
        'key': KugouCrypto.signParamsKey('$nowSec'),
        'clientver': '${KugouCrypto.liteClientver}',
        'appid': '${KugouCrypto.liteAppid}',
        'p': p,
      });
      final req = await _http.postUrl(uri);
      req.headers.set('Content-Type', 'application/octet-stream');
      req.headers.set('Cookie', 'KUGOU_API_MID=${dev.mid}; dfid=${dev.dfid}; userid=${acc.userid}; token=${acc.token}');
      final bytes = base64Decode(aes.str);
      req.contentLength = bytes.length;
      req.add(bytes);
      final resp = await req.close().timeout(const Duration(seconds: 15));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<({List<Song> songs, CloudDiskQuota quota, bool hasMore})> getCloudSongsPaged({
    int page = 1,
    int pageSize = 50,
  }) async {
    final songs = await getCloudSongs(page: page, pageSize: pageSize);
    final used = songs.fold<int>(0, (sum, s) => sum + math.max(3200000, s.durationSec * 40000));
    return (
      songs: songs,
      quota: CloudDiskQuota(
        usedBytes: used,
        totalBytes: 10 * 1024 * 1024 * 1024,
        totalCount: songs.length,
      ),
      hasMore: songs.length >= pageSize,
    );
  }

  Future<bool> addSongToPlaylist(int listId, Song song) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return false;
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final res = await _request(
      path: '/cloudlist.service/v6/add_song',
      method: 'POST',
      params: {'last_time': nowSec, 'last_area': 'gztx', 'userid': uid, 'token': acc.token},
      jsonBody: {
        'userid': uid,
        'token': acc.token,
        'listid': listId,
        'list_ver': 0,
        'type': 0,
        'slow_upload': 1,
        'scene': 'false;null',
        'data': [
          {
            'number': 1,
            'name': '${song.artist} - ${song.title}',
            'hash': song.hash,
            'size': 0,
            'sort': 0,
            'timelen': song.durationSec * 1000,
            'bitrate': 0,
            'album_id': int.tryParse(song.albumId ?? '0') ?? 0,
            'mixsongid': song.mixSongId ?? 0,
          },
        ],
      },
    );
    return res.body['status'] == 1;
  }

  Future<bool> removeSongFromPlaylist(int listId, int fileId) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return false;
    final uid = int.tryParse(acc.userid) ?? 0;
    final res = await _request(
      path: '/v4/delete_songs',
      method: 'POST',
      jsonBody: {
        'listid': listId,
        'userid': uid,
        'data': [
          {'fileid': fileId},
        ],
        'type': 0,
        'token': acc.token,
        'list_ver': 0,
      },
      extraHeaders: {'x-router': 'cloudlist.service.kugou.com'},
    );
    return res.body['status'] == 1;
  }

  // ==================== SEARCH & ARTIST / ALBUM ====================

  Future<List<String>> getHotSearch() async {
    try {
      final res = await _request(
        path: '/api/v3/search/hot',
        method: 'GET',
        baseUrl: 'http://mobilecdn.kugou.com',
        clearDefaultParams: true,
        notSign: true,
        params: {'format': 'json', 'plat': 0, 'count': 20},
      );
      final data = res.body['data'];
      final info = data is Map ? data['info'] : null;
      if (info is List) {
        return info
            .whereType<Map>()
            .map((e) => (e['keyword'] ?? '').toString().trim())
            .where((k) => k.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const ['周杰伦', '林俊杰', '陈奕迅', '邓紫棋', '陶喆', '告五人', '薛之谦', '毛不易'];
  }

  Future<List<Song>> searchSongs(String keyword, {int page = 1, int pageSize = 30}) async {
    final res = await _request(
      path: '/v2/search/song',
      method: 'GET',
      params: {
        'keyword': keyword.trim(),
        'page': page,
        'pagesize': pageSize,
        'platform': 'AndroidFilter',
        'iscorrection': 1,
        'privilegefilter': 0,
        'area_code': 1,
        'dopicfull': 1,
        'clientver': 201,
      },
      extraHeaders: {'x-router': 'complexsearch.kugou.com'},
    );
    final data = res.body['data'];
    final list = data is Map ? (data['lists'] ?? data['info']) : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
  }

  /// 给「列表接口不带封面」和「本地文件没内嵌图」兜底：搜同名歌曲里挑一张
  /// 标题对得上、歌手也对得上的封面。对不上标题就宁可返回空，别贴错图。
  Future<String> findCoverBySearch(String title, String artist) async {
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll(RegExp(r'''[-_·・,，.。()\[\]（）【】!！?？"“”]'''), '');
    final cleanTitle = stripAudioExtension(_stripHtml(title)).trim();
    if (cleanTitle.isEmpty) return '';
    final nt = norm(cleanTitle);
    if (nt.isEmpty) return '';
    final na = norm(stripAudioExtension(_stripHtml(artist)));
    try {
      final res = await searchSongs(
        '$cleanTitle ${artist.trim()}'.trim(),
        pageSize: 20,
      );
      meluneImageLog('[MELUNE v3] findCover search "$cleanTitle" got ${res.length} hits');
      for (final s in res) {
        meluneImageLog('[MELUNE v3]   hit "${s.title}" cover="${s.coverUrl}"');
      }
      String? titleOnlyHit;
      for (final s in res) {
        final cover = s.hdCoverUrl.isNotEmpty ? s.hdCoverUrl : s.coverUrl;
        if (cover.isEmpty) continue;
        final st = norm(s.title);
        if (st.isEmpty) continue;
        final titleHit = st == nt || st.contains(nt) || nt.contains(st);
        if (!titleHit) continue;
        final sa = norm(s.artist);
        final artistHit = na.isEmpty ||
            na == '未知歌手' ||
            na == 'unknown' ||
            sa.contains(na) ||
            na.contains(sa);
        if (artistHit) return cover;
        titleOnlyHit ??= cover;
      }
      return titleOnlyHit ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<List<PlaylistSummary>> searchPlaylists(String keyword, {int page = 1}) async {
    final res = await _request(
      path: '/v1/search/special',
      method: 'GET',
      params: {
        'albumhide': 0,
        'iscorrection': 1,
        'keyword': keyword.trim(),
        'nocollect': 0,
        'page': page,
        'pagesize': 20,
        'platform': 'AndroidFilter',
      },
      extraHeaders: {'x-router': 'complexsearch.kugou.com'},
    );
    final data = res.body['data'];
    final list = data is Map ? data['lists'] : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map(
          (m) => PlaylistSummary(
            id: (m['gid'] ?? m['specialid'] ?? '').toString(),
            globalCollectionId: (m['gid'] ?? '').toString(),
            name: _stripHtml((m['specialname'] ?? '').toString()),
            coverUrl: fixCoverUrl(_pickOrDeep((m['img'] ?? '').toString(), m), 400),
            songCount: _toInt(m['song_count']) ?? 0,
            creator: (m['nickname'] ?? '').toString(),
          ),
        )
        .where((p) => p.globalCollectionId.isNotEmpty && p.name.isNotEmpty)
        .toList();
  }

  Future<List<ArtistSummary>> searchArtists(String keyword, {int page = 1}) async {
    final res = await _request(
      path: '/v1/search/author',
      method: 'GET',
      params: {
        'albumhide': 0,
        'iscorrection': 1,
        'keyword': keyword.trim(),
        'nocollect': 0,
        'page': page,
        'pagesize': 20,
        'platform': 'AndroidFilter',
      },
      extraHeaders: {'x-router': 'complexsearch.kugou.com'},
    );
    final data = res.body['data'];
    final list = data is Map ? data['lists'] : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map(
          (m) => ArtistSummary(
            authorId: (m['AuthorId'] ?? m['author_id'] ?? '').toString(),
            name: _stripHtml((m['AuthorName'] ?? m['author_name'] ?? '').toString()),
            avatarUrl: fixCoverUrl(_pickOrDeep((m['Avatar'] ?? m['avatar'] ?? '').toString(), m), 400),
            songCount: _toInt(m['AudioCount']) ?? 0,
            albumCount: _toInt(m['AlbumCount']) ?? 0,
          ),
        )
        .where((a) => a.authorId.isNotEmpty && a.name.isNotEmpty)
        .toList();
  }

  Future<List<AlbumSummary>> searchAlbums(String keyword, {int page = 1}) async {
    final res = await _request(
      path: '/v1/search/album',
      method: 'GET',
      params: {
        'keyword': keyword.trim(),
        'page': page,
        'pagesize': 20,
        'platform': 'AndroidFilter',
        'iscorrection': 1,
        'category': '1',
        'sorttype': 0,
        'searchsong': 0,
        'clientver': 201,
      },
      extraHeaders: {'x-router': 'complexsearch.kugou.com'},
    );
    final data = res.body['data'];
    final list = data is Map ? data['lists'] : null;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map(
          (m) => AlbumSummary(
            albumId: (m['albumid'] ?? m['AlbumID'] ?? '').toString(),
            name: _stripHtml((m['albumname'] ?? m['AlbumName'] ?? '').toString()),
            artist: _stripHtml((m['singer'] ?? m['SingerName'] ?? '').toString()),
            coverUrl: fixCoverUrl(_pickOrDeep((m['img'] ?? m['sizable_cover'] ?? '').toString(), m), 400),
            publishDate: (m['publish_time'] ?? '').toString(),
          ),
        )
        .where((a) => a.albumId.isNotEmpty && a.name.isNotEmpty)
        .toList();
  }

  Future<List<Song>> getArtistSongs(
    String authorId, {
    int page = 1,
    int pageSize = 40,
    String sort = 'hot', // 'hot' | 'new'
  }) async {
    final dev = await ensureDeviceIdentity();
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final res = await _request(
      baseUrl: 'https://openapi.kugou.com',
      path: '/kmr/v1/audio_group/author',
      method: 'POST',
      jsonBody: {
        'appid': KugouCrypto.liteAppid,
        'clientver': KugouCrypto.liteClientver,
        'mid': dev.mid,
        'clienttime': nowSec,
        'key': KugouCrypto.signParamsKey(nowSec),
        'author_id': int.tryParse(authorId) ?? authorId,
        'pagesize': pageSize,
        'page': page,
        'sort': sort == 'new' ? 2 : 1,
        'area_code': 'all',
      },
      extraHeaders: {'x-router': 'openapi.kugou.com', 'kg-tid': '220'},
    );
    final list = res.body['data'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
  }

  /// Cleanly parses KuGou `/kmr/v3/author` artist biographies (`long_intro` is frequently a
  /// structured `List<Map>` of `[{"title": "...", "content": "..."}]` or stringified JSON).
  static String parseArtistIntro(dynamic longIntro, dynamic fallbackIntro) {
    final blocks = <String>[];

    void absorbList(List<dynamic> items) {
      for (final item in items) {
        if (item is Map) {
          final title = _stripHtml((item['title'] ?? '').toString()).trim();
          final content = _stripHtml((item['content'] ?? item['desc'] ?? '').toString()).trim();
          if (content.isNotEmpty) {
            if (title.isNotEmpty && title != '基本资料' && !content.startsWith(title)) {
              blocks.add('$title\n$content');
            } else {
              blocks.add(content);
            }
          }
        } else if (item != null) {
          final s = _stripHtml(item.toString()).trim();
          if (s.isNotEmpty) blocks.add(s);
        }
      }
    }

    if (longIntro is List) {
      absorbList(longIntro);
    } else if (longIntro is String) {
      final trimmed = longIntro.trim();
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is List) absorbList(decoded);
        } catch (_) {
          // Handle Dart-style `[{content: ...}]` fallback gracefully
          final m = RegExp(r'content\s*:\s*([^}\]]+)').allMatches(trimmed);
          for (final hit in m) {
            final seg = (hit.group(1) ?? '').trim();
            if (seg.isNotEmpty) blocks.add(seg);
          }
        }
      } else if (trimmed.isNotEmpty) {
        blocks.add(_stripHtml(trimmed));
      }
    }

    if (blocks.isNotEmpty) return blocks.join('\n\n');
    if (fallbackIntro is List) {
      absorbList(fallbackIntro);
      if (blocks.isNotEmpty) return blocks.join('\n\n');
    }
    final fb = _stripHtml((fallbackIntro ?? '').toString()).trim();
    if (fb.startsWith('[{') && fb.contains('content:')) {
      final m = RegExp(r'content\s*:\s*([^}\]]+)').allMatches(fb);
      final extracted = m.map((e) => (e.group(1) ?? '').trim()).where((e) => e.isNotEmpty).toList();
      if (extracted.isNotEmpty) return extracted.join('\n\n');
    }
    return fb;
  }

  Future<ArtistSummary?> getArtistDetail(String authorId) async {
    if (authorId.trim().isEmpty) return null;
    try {
      final res = await _request(
        path: '/kmr/v3/author',
        method: 'POST',
        jsonBody: {'author_id': int.tryParse(authorId) ?? authorId},
        extraHeaders: {'x-router': 'openapi.kugou.com', 'kg-tid': '36'},
      );
      final raw = res.body['data'];
      final d = raw is List && raw.isNotEmpty && raw.first is Map
          ? raw.first as Map
          : (raw is Map ? raw : null);
      if (d == null) return null;
      return ArtistSummary(
        authorId: authorId,
        name: _stripHtml((d['author_name'] ?? d['singername'] ?? '').toString()),
        avatarUrl: fixCoverUrl(_pickOrDeep((d['sizable_avatar'] ?? d['avatar'] ?? d['imgurl'] ?? '').toString(), d), 480),
        songCount: _toInt(d['song_count'] ?? d['audio_count']) ?? 0,
        albumCount: _toInt(d['album_count']) ?? 0,
        fansCount: _toInt(d['fansnums'] ?? d['fans_count'] ?? d['fans']) ?? 0,
        intro: parseArtistIntro(d['long_intro'], d['intro']),
        birthday: (d['birthday'] ?? '').toString().trim(),
        isFollowed: _toInt(d['is_follow']) == 1,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<AlbumSummary>> getArtistAlbums(
    String authorId, {
    int page = 1,
    int pageSize = 30,
    String sort = 'new',
  }) async {
    if (authorId.trim().isEmpty) return const [];
    try {
      final res = await _request(
        path: '/kmr/v1/author/albums',
        method: 'POST',
        jsonBody: {
          'author_id': int.tryParse(authorId) ?? authorId,
          'pagesize': pageSize,
          'page': page,
          'sort': sort == 'hot' ? 3 : 1,
          'category': 1,
          'area_code': 'all',
        },
        extraHeaders: {'x-router': 'openapi.kugou.com', 'kg-tid': '36'},
      );
      final list = res.body['data'];
      if (list is! List) return const [];
      return list
          .whereType<Map>()
          .map(
            (m) => AlbumSummary(
              albumId: (m['album_id'] ?? m['albumid'] ?? '').toString(),
              name: _stripHtml((m['album_name'] ?? m['albumname'] ?? '').toString()),
              artist: _stripHtml((m['author_name'] ?? m['singername'] ?? '').toString()),
              authorId: authorId,
              coverUrl: fixCoverUrl(_pickOrDeep((m['sizable_cover'] ?? m['img'] ?? '').toString(), m), 400),
              publishDate: (m['publish_date'] ?? m['publish_time'] ?? '').toString(),
              intro: (m['intro'] ?? '').toString().trim(),
            ),
          )
          .where((a) => a.albumId.isNotEmpty && a.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> setArtistFollow(String authorId, {required bool follow}) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return false;
    final singerId = int.tryParse(authorId) ?? 0;
    if (singerId <= 0) return false;
    final uid = int.tryParse(acc.userid) ?? 0;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final enc = KugouCrypto.aesEncryptRandom({'singerid': singerId, 'token': acc.token});
      // KuGou /followservice/v3/(un)follow_singer requires PKCS1 v1.5 RSA (`rsaEncrypt2` in artist_follow.js),
      // NOT raw no-padding RSA! Fixes Issue #146 ("关注歌手提示操作失败").
      final p = KugouCrypto.rsaEncryptPkcs1Hex({'clienttime': nowSec, 'key': enc.key});
      final res = await _request(
        path: follow ? '/followservice/v3/follow_singer' : '/followservice/v3/unfollow_singer',
        method: 'POST',
        params: {'clienttime': nowSec},
        jsonBody: {
          'plat': 0,
          'userid': uid,
          'singerid': singerId,
          'source': 7,
          'p': p,
          'params': enc.str,
        },
      );
      return _toInt(res.body['status']) == 1 || _toInt(res.body['error_code']) == 0;
    } catch (_) {
      return false;
    }
  }

  Future<AlbumSummary?> getAlbumDetail(String albumId) async {
    if (albumId.trim().isEmpty) return null;
    try {
      final res = await _request(
        path: '/kmr/v2/albums',
        method: 'POST',
        jsonBody: {
          'data': [
            {'album_id': albumId},
          ],
          'is_buy': 0,
          'fields': 'album_id,album_name,publish_date,sizable_cover,intro,language,authors,author_name,trans_param',
        },
        extraHeaders: {'x-router': 'openapi.kugou.com', 'kg-tid': '255'},
      );
      final raw = res.body['data'];
      final d = raw is List && raw.isNotEmpty && raw.first is Map
          ? raw.first as Map
          : (raw is Map ? raw : null);
      if (d == null) return null;
      var authorId = '';
      if (d['authors'] is List && (d['authors'] as List).isNotEmpty && (d['authors'] as List).first is Map) {
        authorId = ((d['authors'] as List).first as Map)['author_id']?.toString() ?? '';
      }
      return AlbumSummary(
        albumId: albumId,
        name: _stripHtml((d['album_name'] ?? '').toString()),
        artist: _stripHtml((d['author_name'] ?? '').toString()),
        authorId: authorId,
        coverUrl: fixCoverUrl(_pickOrDeep((d['sizable_cover'] ?? '').toString(), d), 480),
        publishDate: (d['publish_date'] ?? '').toString().trim(),
        language: (d['language'] ?? '').toString().trim(),
        intro: (d['intro'] ?? '').toString().trim(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<HotSearchTabItem>> getHotSearchTabs() async {
    final hot = await getHotSearch();
    return [
      HotSearchTabItem(title: '热搜榜', keywords: hot.take(12).toList()),
      const HotSearchTabItem(
        title: '华语经典',
        keywords: ['王菲', '周杰伦', '陈奕迅', '林俊杰', '张国荣', '邓紫棋', '陶喆', '孙燕姿'],
      ),
      const HotSearchTabItem(
        title: '独立与现场',
        keywords: ['告五人', '草东没有派对', '万能青年旅店', '毛不易', '落日飞车', '橘子海', '方大同', '袁娅维'],
      ),
      const HotSearchTabItem(
        title: '日韩欧美',
        keywords: ['YOASOBI', '米津玄师', '宇多田光', 'Taylor Swift', 'The Weeknd', 'Billie Eilish', 'NewJeans', 'Aimer'],
      ),
    ];
  }

  Future<List<Song>> getAlbumSongs(String albumId, {int page = 1, int pageSize = 50}) async {
    final res = await _request(
      path: '/v1/album_audio/lite',
      method: 'POST',
      jsonBody: {
        'album_id': albumId,
        'is_buy': '',
        'page': page,
        'pagesize': pageSize,
      },
      extraHeaders: {'x-router': 'openapi.kugou.com', 'kg-tid': '255'},
    );
    final data = res.body['data'];
    final list = data is Map ? (data['songs'] ?? data['info']) : (data is List ? data : null);
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
        .where((s) => s.hash.isNotEmpty)
        .toList();
  }

  // ==================== STREAM URL, CLIMAX, KRC LYRICS & COMMENTS ====================

  static const List<String> _privUrlQualities = <String>[
    '128',
    '320',
    'flac',
    'high',
    'multitrack',
    'viper_atmos',
    'viper_tape',
    'viper_clear',
    'super',
  ];

  static int _qualityRank(AudioQuality q) => switch (q) {
        AudioQuality.standard => 1,
        AudioQuality.high320 => 2,
        AudioQuality.flac => 3,
        AudioQuality.hiRes => 4,
      };

  static Set<AudioQuality> _qualitiesUpTo(AudioQuality maxQ) {
    final rank = _qualityRank(maxQ);
    return {
      for (final q in AudioQuality.values)
        if (_qualityRank(q) <= rank) q,
    };
  }

  static String? _cleanTierHash(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    return s.length >= 16 ? s : null;
  }

  final Map<String, ({DateTime fetchedAt, Map<String, dynamic> body})>
      _privilegeLiteCache = {};

  /// Queries KuGou `/v2/get_res_privilege/lite` (`x-router: media.store.kugou.com`) with
  /// a 5-minute in-memory LRU cache to obtain authoritative `relate_goods` / `trans_param`
  /// independent per-tier hashes even for playlist / Favorites songs that only carry a 128k hash.
  Future<Map<String, dynamic>?> getSongPrivilegeLite(
    String hash, {
    String? albumId,
  }) async {
    final clean = hash.trim().toLowerCase();
    if (clean.isEmpty) return null;
    final cacheKey = '$clean|${albumId ?? ''}';
    final cached = _privilegeLiteCache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) <
            const Duration(minutes: 5)) {
      return cached.body;
    }
    try {
      final res = await _request(
        path: '/v2/get_res_privilege/lite',
        method: 'POST',
        jsonBody: {
          'appid': KugouCrypto.stdAppid,
          'area_code': 1,
          'behavior': 'play',
          'clientver': KugouCrypto.stdClientver,
          'need_hash_offset': 1,
          'relate': 1,
          'support_verify': 1,
          'resource': [
            {
              'type': 'audio',
              'page_id': 0,
              'hash': clean,
              'album_id': int.tryParse(albumId ?? '0') ?? 0,
            },
          ],
          'qualities': _privUrlQualities,
        },
        extraHeaders: {
          'x-router': 'media.store.kugou.com',
          'Content-Type': 'application/json',
        },
      );
      if (res.body.isNotEmpty) {
        _privilegeLiteCache[cacheKey] = (
          fetchedAt: DateTime.now(),
          body: res.body,
        );
        if (_privilegeLiteCache.length > 80) {
          _privilegeLiteCache.remove(_privilegeLiteCache.keys.first);
        }
        return res.body;
      }
    } catch (_) {}
    return null;
  }

  /// Extracts independent per-tier hashes from KuGou `/v2/get_res_privilege/lite` (`relate_goods`,
  /// `trans_param`, and `quality_vip`) so Hi-Res / FLAC / 320k NEVER fall back to 128k hashes.
  static ExtractedQualityHashes extractQualityHashesFromPrivilege(
    Map<String, dynamic> privBody, {
    Song? song,
  }) {
    final rawData = privBody['data'];
    final firstData = (rawData is List && rawData.isNotEmpty && rawData.first is Map)
        ? Map<String, dynamic>.from(rawData.first as Map)
        : (rawData is Map ? Map<String, dynamic>.from(rawData) : const <String, dynamic>{});
    final goods = firstData['relate_goods'] is List
        ? (firstData['relate_goods'] as List).whereType<Map>().toList()
        : const <Map>[];
    final rawQVip = privBody['quality_vip'];
    final qVipList = (rawQVip is List &&
            rawQVip.isNotEmpty &&
            rawQVip.first is Map &&
            (rawQVip.first as Map)['qualities'] is List)
        ? ((rawQVip.first as Map)['qualities'] as List).whereType<Map>().toList()
        : const <Map>[];
    final hasAuthoritativeCatalog = goods.isNotEmpty || qVipList.isNotEmpty;

    String? high = hasAuthoritativeCatalog ? null : _cleanTierHash(song?.hashHigh);
    String? flac = hasAuthoritativeCatalog ? null : _cleanTierHash(song?.hashFlac);
    String? ogg320;
    String? mp3320 = hasAuthoritativeCatalog ? null : _cleanTierHash(song?.hash320);
    String? ogg128;
    String? mp3128 = _cleanTierHash(song?.hash);

    final transParam = firstData['trans_param'];
    if (transParam is Map) {
      ogg320 ??= _cleanTierHash(transParam['ogg_320_hash']);
      ogg128 ??= _cleanTierHash(transParam['ogg_128_hash']);
    }

    for (final g in goods) {
      final h = _cleanTierHash(g['hash']);
      if (h == null) continue;
      final info = g['info'] is Map ? g['info'] as Map : const {};
      final size = _toInt(info['filesize'] ?? g['filesize']) ?? 1;
      if (size == 0) continue;
      final lvl = _toInt(g['level']) ?? 0;
      final q = (g['quality'] ?? '').toString().trim().toLowerCase();
      final ext = (info['extname'] ?? g['extname'] ?? '').toString().trim().toLowerCase();
      final br = _toInt(info['bitrate'] ?? g['bitrate']) ?? 0;
      if (high == null && (lvl == 6 || q == 'high') && ext != 'mp3' && ext != 'ogg') {
        high = h;
      } else if (flac == null && (lvl == 5 || q == 'flac') && ext != 'mp3' && ext != 'ogg') {
        flac = h;
      } else if (mp3320 == null && (lvl == 4 || q == '320') && (br == 0 || br >= 256)) {
        mp3320 = h;
      } else if (ogg128 == null && lvl == 1 && q == '128') {
        ogg128 = h;
      } else if (mp3128 == null && (lvl == 2 || q == '128')) {
        mp3128 = h;
      }
    }

    for (final item in qVipList) {
      final h = _cleanTierHash(item['hash']);
      if (h == null || item['exists'] == false) continue;
      final q = (item['quality'] ?? '').toString().trim().toLowerCase();
      final ext = (item['extname'] ?? '').toString().trim().toLowerCase();
      if (q == 'high' && high == null && ext != 'mp3' && ext != 'ogg') {
        high = h;
      } else if (q == 'flac' && flac == null && ext != 'mp3' && ext != 'ogg') {
        flac = h;
      } else if (q == '320') {
        if (ext == 'ogg') {
          ogg320 ??= h;
        } else {
          mp3320 ??= h;
        }
      } else if (q == '128') {
        if (ext == 'ogg') {
          ogg128 ??= h;
        } else {
          mp3128 ??= h;
        }
      }
    }

    // Never allow duplicated lower-tier hashes to masquerade as higher tiers
    final low128 = mp3128?.toLowerCase();
    final mid320 = mp3320?.toLowerCase();
    final flacH = flac?.toLowerCase();
    if (mp3320 != null && low128 != null && mp3320.toLowerCase() == low128) {
      mp3320 = null;
    }
    if (flac != null &&
        ((low128 != null && flac.toLowerCase() == low128) ||
            (mid320 != null && flac.toLowerCase() == mid320))) {
      flac = null;
    }
    if (high != null &&
        ((low128 != null && high.toLowerCase() == low128) ||
            (mid320 != null && high.toLowerCase() == mid320) ||
            (flacH != null && high.toLowerCase() == flacH))) {
      high = null;
    }

    return ExtractedQualityHashes(
      high: high,
      flac: flac,
      ogg320: ogg320,
      mp3320: mp3320,
      ogg128: ogg128,
      mp3128: mp3128,
    );
  }

  /// Picks the exact URL and matching entry map for `desiredQuality` from KuGou `/v6/priv_url`.
  /// Supports BOTH real KuGou payload shapes:
  /// 1. Multi-entry list (`data: [{quality, info, url, fail_process}, ...]`), checking
  ///    `fail_process: ['buy']` per-entry so a paid Hi-Res/FLAC entry never aborts playable 320k/128k;
  /// 2. Single-entry indexed slot array (`url: [128, 320, flac, high]`), walking down from
  ///    `desiredQuality` index without blindly picking `url[0]`.
  static ({String url, Map<String, dynamic> entry, bool rejectedByBuy})
      pickPrivSelectionForQuality(
    Map<String, dynamic> body,
    AudioQuality desiredQuality, {
    bool allowBuy = false,
  }) {
    bool isValidUrl(String u) =>
        u.startsWith('http://') || u.startsWith('https://');
    bool entryHasBuy(Map<String, dynamic> m) {
      final fp = m['fail_process'];
      return fp is List &&
          fp.any((x) => (x ?? '').toString().trim().toLowerCase() == 'buy');
    }

    final rawData = body['data'];

    // Shape 1: Multi-entry quality list (`data: [{quality, url, ...}, ...]`)
    if (rawData is List && rawData.length > 1) {
      final byQ = <AudioQuality, ({String url, Map<String, dynamic> entry})>{};
      var sawBuy = false;
      for (final e in rawData.whereType<Map>()) {
        final m = Map<String, dynamic>.from(e);
        final urls = _extractUrls(m);
        if (urls.isEmpty) continue;
        final info = m['info'] is Map
            ? Map<String, dynamic>.from(m['info'] as Map)
            : const <String, dynamic>{};
        final q = _parsePrivQualityTag(
              (m['quality'] ?? info['quality'] ?? '').toString(),
              ext: (m['extName'] ?? m['extname'] ?? info['extname'] ?? '')
                  .toString(),
              bitRate: _toInt(m['bitRate'] ?? m['bitrate'] ?? info['bitrate']) ??
                  0,
            ) ??
            AudioQuality.standard;
        if (!allowBuy && q != AudioQuality.standard && entryHasBuy(m)) {
          sawBuy = true;
          continue;
        }
        byQ.putIfAbsent(q, () => (url: urls.first, entry: m));
      }
      final order = <AudioQuality>[
        desiredQuality,
        if (desiredQuality == AudioQuality.hiRes) AudioQuality.flac,
        if (desiredQuality == AudioQuality.hiRes ||
            desiredQuality == AudioQuality.flac)
          AudioQuality.high320,
        AudioQuality.standard,
      ];
      for (final q in order) {
        final hit = byQ[q];
        if (hit != null) {
          return (url: hit.url, entry: hit.entry, rejectedByBuy: false);
        }
      }
      if (byQ.isNotEmpty) {
        final first = byQ.values.first;
        return (url: first.url, entry: first.entry, rejectedByBuy: false);
      }
      if (sawBuy) {
        return (url: '', entry: const {}, rejectedByBuy: true);
      }
    }

    // Shape 2: Single record (or top-level body) with indexed `url[]` slot array
    final firstItem = (rawData is List && rawData.isNotEmpty && rawData.first is Map)
        ? Map<String, dynamic>.from(rawData.first as Map)
        : (rawData is Map
            ? Map<String, dynamic>.from(rawData)
            : const <String, dynamic>{});
    final effectiveEntry = firstItem.isNotEmpty ? firstItem : body;

    if (!allowBuy &&
        desiredQuality != AudioQuality.standard &&
        (entryHasBuy(effectiveEntry) || hasBuyFailProcess(body))) {
      return (url: '', entry: effectiveEntry, rejectedByBuy: true);
    }

    final rawUrlField = firstItem['url'] ?? body['url'];
    if (rawUrlField is String) {
      final clean = rawUrlField.trim();
      if (isValidUrl(clean)) {
        return (url: clean, entry: effectiveEntry, rejectedByBuy: false);
      }
    }
    if (rawUrlField is List && rawUrlField.isNotEmpty) {
      final list = rawUrlField
          .map((v) => v is String ? v.trim() : '')
          .toList(growable: false);
      if (list.length == 1) {
        return (
          url: isValidUrl(list.first) ? list.first : '',
          entry: effectiveEntry,
          rejectedByBuy: false,
        );
      }
      final desiredIdx = _privUrlQualities.indexOf(desiredQuality.apiValue);
      if (desiredIdx >= 0) {
        var idx = math.min(desiredIdx, list.length - 1);
        while (idx >= 0) {
          if (isValidUrl(list[idx])) {
            return (
              url: list[idx],
              entry: effectiveEntry,
              rejectedByBuy: false,
            );
          }
          idx -= 1;
        }
      }
      for (var i = math.min(3, list.length - 1); i >= 0; i--) {
        if (isValidUrl(list[i])) {
          return (url: list[i], entry: effectiveEntry, rejectedByBuy: false);
        }
      }
      for (final u in list) {
        if (isValidUrl(u)) {
          return (url: u, entry: effectiveEntry, rejectedByBuy: false);
        }
      }
    }

    final fallback = _extractUrls(body);
    return (
      url: fallback.isNotEmpty ? fallback.first : '',
      entry: effectiveEntry,
      rejectedByBuy: false,
    );
  }

  /// Picks the exact URL matching `desiredQuality` from KuGou `/v6/priv_url`.
  static String pickPrivUrlForQuality(
    Map<String, dynamic> body,
    AudioQuality desiredQuality,
  ) {
    return pickPrivSelectionForQuality(
      body,
      desiredQuality,
      allowBuy: true,
    ).url;
  }

  /// Extracts all non-empty standard quality slots (`128 / 320 / flac / high`) from `/v6/priv_url`
  /// across both single-record `url[]` slot arrays and multi-entry `data[]` lists.
  static Set<AudioQuality> extractPrivUrlAvailableQualities(
    Map<String, dynamic> body,
  ) {
    final out = <AudioQuality>{};
    final rawData = body['data'];
    if (rawData is List && rawData.length > 1) {
      for (final e in rawData.whereType<Map>()) {
        final m = Map<String, dynamic>.from(e);
        if (_extractUrls(m).isEmpty) continue;
        final info = m['info'] is Map
            ? Map<String, dynamic>.from(m['info'] as Map)
            : const <String, dynamic>{};
        final q = _parsePrivQualityTag(
          (m['quality'] ?? info['quality'] ?? '').toString(),
          ext: (m['extName'] ?? m['extname'] ?? info['extname'] ?? '')
              .toString(),
          bitRate: _toInt(m['bitRate'] ?? m['bitrate'] ?? info['bitrate']) ?? 0,
        );
        if (q != null) out.add(q);
      }
      if (out.isNotEmpty) return out;
    }
    final firstItem = (rawData is List && rawData.isNotEmpty && rawData.first is Map)
        ? Map<String, dynamic>.from(rawData.first as Map)
        : (rawData is Map ? Map<String, dynamic>.from(rawData) : const <String, dynamic>{});
    final rawUrlField = firstItem['url'] ?? body['url'];
    if (rawUrlField is List && rawUrlField.length > 1) {
      bool isValid(dynamic v) =>
          v is String && (v.trim().startsWith('http://') || v.trim().startsWith('https://'));
      if (rawUrlField.isNotEmpty && isValid(rawUrlField[0])) out.add(AudioQuality.standard);
      if (rawUrlField.length > 1 && isValid(rawUrlField[1])) out.add(AudioQuality.high320);
      if (rawUrlField.length > 2 && isValid(rawUrlField[2])) out.add(AudioQuality.flac);
      if (rawUrlField.length > 3 && isValid(rawUrlField[3])) out.add(AudioQuality.hiRes);
    }
    return out;
  }

  /// Intercepts KuGou `fail_process: ['buy']` responses (30s preview URLs for paid tiers).
  static bool hasBuyFailProcess(Map<String, dynamic> body) {
    final rawData = body['data'];
    final firstItem = (rawData is List && rawData.isNotEmpty && rawData.first is Map)
        ? rawData.first as Map
        : (rawData is Map ? rawData : const {});
    final fp = body['fail_process'] ?? firstItem['fail_process'];
    return fp is List && fp.any((x) => (x ?? '').toString().trim().toLowerCase() == 'buy');
  }

  /// Detects 30s/60s trial snippets honestly from upstream flags, duration, or fileSize/bitrate.
  static bool isTrialSnippet(
    Map<String, dynamic> body,
    int expectedDurationSec, {
    AudioQuality quality = AudioQuality.standard,
    String resolvedUrl = '',
  }) {
    final rawData = body['data'];
    final firstItem = (rawData is List && rawData.isNotEmpty && rawData.first is Map)
        ? rawData.first as Map
        : (rawData is Map ? rawData : const {});
    final transParam = body['trans_param'] is Map ? body['trans_param'] as Map : const {};
    if (body['is_try_listen'] == 1 ||
        body['free_part'] == 1 ||
        firstItem['is_try_listen'] == 1 ||
        firstItem['free_part'] == 1 ||
        firstItem['is_free_part'] == 1 ||
        transParam['is_free_part'] == 1) {
      return true;
    }

    final info = firstItem['info'] is Map ? firstItem['info'] as Map : const {};
    final rawTimeLen = _toInt(
          body['timeLength'] ??
              body['timelength'] ??
              firstItem['timeLength'] ??
              firstItem['timelength'] ??
              info['duration'],
        ) ??
        0;
    final actualSec = rawTimeLen > 1000 ? rawTimeLen / 1000.0 : rawTimeLen.toDouble();
    if (expectedDurationSec >= 90 &&
        actualSec > 0 &&
        actualSec <= 75 &&
        expectedDurationSec - actualSec >= 30) {
      return true;
    }
    if (actualSec > 75) return false;

    final fileSize = _toInt(
          body['fileSize'] ??
              body['filesize'] ??
              firstItem['fileSize'] ??
              firstItem['filesize'] ??
              info['filesize'],
        ) ??
        0;
    final rawBr = _toInt(
          body['bitRate'] ??
              body['bitrate'] ??
              firstItem['bitRate'] ??
              firstItem['bitrate'] ??
              info['bitrate'],
        ) ??
        0;
    final normBr = rawBr > 10000 ? rawBr / 1000.0 : rawBr.toDouble();
    var ext = (body['extName'] ?? body['extname'] ?? info['extname'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (ext.isEmpty && resolvedUrl.isNotEmpty) {
      final m = RegExp(r'\.(flac|ogg|mp3|m4a|wav|aac)(?:\?|#|$)', caseSensitive: false)
          .firstMatch(resolvedUrl);
      if (m != null) ext = m.group(1)!.toLowerCase();
    }
    final brKbps = (normBr >= 64 && normBr <= 6400)
        ? normBr
        : (ext == 'mp3' || ext == 'ogg' || ext == 'aac' || ext == 'm4a')
            ? 128.0
            : (ext == 'flac'
                ? 700.0
                : switch (quality) {
                    AudioQuality.hiRes => 1100.0,
                    AudioQuality.flac => 700.0,
                    AudioQuality.high320 => 320.0,
                    AudioQuality.standard => 128.0,
                  });
    if (expectedDurationSec >= 90 && fileSize > 0 && brKbps > 0) {
      final estSec = (fileSize * 8) / (brKbps * 1000);
      if (estSec <= 72 && estSec < expectedDurationSec * 0.62) {
        return true;
      }
    }
    return false;
  }

  /// Computes honest stream quality from real URL extension, bitrate, and filesize/duration
  /// instead of trusting stale 128k input-hash metadata returned by `/v6/priv_url`.
  static ({AudioQuality quality, String sourceTag}) formatVerifiedQualityTag(
    Map<String, dynamic> body,
    AudioQuality fallbackQuality, {
    String resolvedUrl = '',
    int expectedDurationSec = 0,
  }) {
    final rawData = body['data'];
    final firstItem = (rawData is List && rawData.isNotEmpty && rawData.first is Map)
        ? rawData.first as Map
        : (rawData is Map ? rawData : const {});
    final info = firstItem['info'] is Map ? firstItem['info'] as Map : const {};

    final rawBitrate = _toInt(
          body['bitRate'] ??
              body['bitrate'] ??
              firstItem['bitRate'] ??
              firstItem['bitrate'] ??
              info['bitrate'],
        ) ??
        0;
    var bitRateKbps = rawBitrate > 10000 ? (rawBitrate / 1000).round() : rawBitrate;

    var ext = (body['extName'] ??
            body['extname'] ??
            firstItem['extName'] ??
            firstItem['extname'] ??
            info['extname'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();

    var urlExt = '';
    if (resolvedUrl.isNotEmpty) {
      final m = RegExp(
        r'\.(flac|ogg|mp3|m4a|wav|aac|alac|dsf|dff)(?:\?|#|$)',
        caseSensitive: false,
      ).firstMatch(resolvedUrl);
      if (m != null) urlExt = m.group(1)!.toLowerCase();
    }

    // Prioritize explicit lossless URL extension over stale input-hash lossy body metadata!
    final isUrlLossless = const {'flac', 'wav', 'alac', 'dsf', 'dff'}.contains(urlExt);
    final isUrlLossy = const {'mp3', 'ogg', 'aac', 'm4a'}.contains(urlExt);
    final bodyWasLossy = const {'mp3', 'ogg', 'aac', 'm4a'}.contains(ext);
    if (isUrlLossless) {
      ext = urlExt;
      if (bodyWasLossy && bitRateKbps > 0 && bitRateKbps < 400) {
        bitRateKbps = 0;
      }
    } else if (isUrlLossy && (ext.isEmpty || ext == 'flac' || ext == 'wav')) {
      ext = urlExt;
    } else if (ext.isEmpty && urlExt.isNotEmpty) {
      ext = urlExt;
    }

    if (bitRateKbps <= 0 && !(isUrlLossless && bodyWasLossy)) {
      final fileSize = _toInt(
            body['fileSize'] ??
                body['filesize'] ??
                firstItem['fileSize'] ??
                firstItem['filesize'] ??
                info['filesize'],
          ) ??
          0;
      final rawTimeLen = _toInt(
            body['timeLength'] ??
                body['timelength'] ??
                firstItem['timeLength'] ??
                firstItem['timelength'] ??
                info['duration'],
          ) ??
          0;
      final durSec = rawTimeLen > 1000
          ? rawTimeLen / 1000.0
          : (rawTimeLen > 0 ? rawTimeLen.toDouble() : expectedDurationSec.toDouble());
      if (fileSize > 64000 && durSec >= 15) {
        bitRateKbps = ((fileSize * 8) / (durSec * 1000)).round();
      }
    }

    if (const {'mp3', 'ogg', 'aac', 'm4a'}.contains(ext)) {
      if (bitRateKbps >= 256 || (bitRateKbps == 0 && fallbackQuality == AudioQuality.high320)) {
        return (
          quality: AudioQuality.high320,
          sourceTag: ext == 'ogg' ? 'OGG 320k' : '高品 320k',
        );
      }
      // If caller selected slot[1]=320 from priv_url whose body still echoed input 128k mp3,
      // recognize high320 when URL itself is not explicitly a 128k trial path and fallback is 320.
      if (fallbackQuality == AudioQuality.high320 && bodyWasLossy && bitRateKbps == 128 && rawData is List) {
        return (
          quality: AudioQuality.high320,
          sourceTag: ext == 'ogg' ? 'OGG 320k' : '高品 320k',
        );
      }
      return (
        quality: AudioQuality.standard,
        sourceTag: ext == 'ogg' ? 'OGG 128k' : '标准 128k',
      );
    }

    if (const {'flac', 'wav', 'alac', 'dsf', 'dff'}.contains(ext)) {
      if (bitRateKbps >= 1100 || (bitRateKbps == 0 && fallbackQuality == AudioQuality.hiRes)) {
        return (quality: AudioQuality.hiRes, sourceTag: 'Hi-Res');
      }
      return (quality: AudioQuality.flac, sourceTag: '无损 FLAC');
    }

    if (bitRateKbps >= 1100) return (quality: AudioQuality.hiRes, sourceTag: 'Hi-Res');
    if (bitRateKbps >= 500) return (quality: AudioQuality.flac, sourceTag: '无损 FLAC');
    if (bitRateKbps >= 256) return (quality: AudioQuality.high320, sourceTag: '高品 320k');
    if (bitRateKbps > 0) return (quality: AudioQuality.standard, sourceTag: '标准 128k');

    return switch (fallbackQuality) {
      AudioQuality.hiRes => (quality: AudioQuality.hiRes, sourceTag: 'Hi-Res'),
      AudioQuality.flac => (quality: AudioQuality.flac, sourceTag: '无损 FLAC'),
      AudioQuality.high320 => (quality: AudioQuality.high320, sourceTag: '高品 320k'),
      AudioQuality.standard => (quality: AudioQuality.standard, sourceTag: '标准 128k'),
    };
  }

  /// 1:1 v2.9.1 4-stage official KuGou stream resolution pipeline:
  /// 1. `/v2/get_res_privilege/lite` resolves independent per-tier hashes (`high/flac/ogg320/mp3320`)
  ///    even when Playlist / Favorites endpoints only supplied a 128k base hash;
  /// 2. Interleaved `/v6/priv_url` (slot-indexed URL extraction) + `/v5/url` (`notSign: true`)
  ///    with honest extension/bitrate verification and `fail_process:['buy']` trial interception;
  /// 3. KuGou Concept Edition Favorite-Page Unlock (`ppage_id=356753938`);
  /// 4. Trial snippet fallback (`free_part=1`) only if all full-length paths failed.
  Future<ResolvedPlayStream?> resolveSongStream(
    Song song,
    AudioQuality preferredQuality,
  ) async {
    final catalogHash = song.hash.isNotEmpty
        ? song.hash
        : song.hashForQuality(AudioQuality.standard);
    if (catalogHash.isEmpty) return null;

    var hashes = ExtractedQualityHashes(
      high: _cleanTierHash(song.hashHigh),
      flac: _cleanTierHash(song.hashFlac),
      mp3320: _cleanTierHash(song.hash320),
      mp3128: _cleanTierHash(catalogHash),
    );
    var privResolved = false;

    // Stage 1: Resolve authoritative per-tier hashes via `/v2/get_res_privilege/lite`
    // (critical for Playlist & Favorites tracks that omit hash_flac / hash_320 / hash_high!).
    final privBody = await getSongPrivilegeLite(catalogHash, albumId: song.albumId);
    if (privBody != null) {
      hashes = extractQualityHashesFromPrivilege(privBody, song: song);
      privResolved = true;
    }
    final catalogAvail = privResolved ? hashes.availableQualities : null;
    if (kMeluneKgResolveDebug) {
      debugPrint(
        '[KG-RESOLVE] hash=$catalogHash priv=$privResolved tiers{high=${hashes.high} flac=${hashes.flac} 320=${hashes.mp3320} 128=${hashes.mp3128}} want=${preferredQuality.label}',
      );
    }


    // Build deduplicated resolution attempts matching v2.9.1 `urlResolver.ts`
    final attempts = <({String hash, String quality, AudioQuality label, bool useNew})>[];
    final seen = <String>{};
    void pushAttempt(String? h, String q, AudioQuality label, {bool useNew = false}) {
      final clean = (h ?? '').trim();
      if (clean.isEmpty) return;
      final key = '${clean.toLowerCase()}|$q|${useNew ? 'new' : 'v5'}';
      if (seen.add(key)) {
        attempts.add((hash: clean, quality: q, label: label, useNew: useNew));
      }
    }

    if (preferredQuality == AudioQuality.hiRes) {
      pushAttempt(hashes.high ?? catalogHash, 'high', AudioQuality.hiRes, useNew: true);
      pushAttempt(hashes.high, 'high', AudioQuality.hiRes, useNew: false);
      pushAttempt(hashes.flac ?? catalogHash, 'flac', AudioQuality.flac, useNew: true);
      pushAttempt(hashes.flac, 'flac', AudioQuality.flac, useNew: false);
      pushAttempt(hashes.ogg320, '320', AudioQuality.high320, useNew: false);
      pushAttempt(hashes.mp3320, '320', AudioQuality.high320, useNew: false);
      pushAttempt(hashes.mp3320 ?? catalogHash, '320', AudioQuality.high320, useNew: true);
    } else if (preferredQuality == AudioQuality.flac) {
      pushAttempt(hashes.flac ?? catalogHash, 'flac', AudioQuality.flac, useNew: true);
      pushAttempt(hashes.flac, 'flac', AudioQuality.flac, useNew: false);
      pushAttempt(hashes.ogg320, '320', AudioQuality.high320, useNew: false);
      pushAttempt(hashes.mp3320, '320', AudioQuality.high320, useNew: false);
      pushAttempt(hashes.mp3320 ?? catalogHash, '320', AudioQuality.high320, useNew: true);
    } else if (preferredQuality == AudioQuality.high320) {
      pushAttempt(hashes.ogg320, '320', AudioQuality.high320, useNew: false);
      pushAttempt(hashes.mp3320, '320', AudioQuality.high320, useNew: false);
      pushAttempt(hashes.mp3320 ?? catalogHash, '320', AudioQuality.high320, useNew: true);
    }

    pushAttempt(hashes.ogg128, '128', AudioQuality.standard, useNew: false);
    pushAttempt(hashes.mp3128 ?? catalogHash, '128', AudioQuality.standard, useNew: false);
    pushAttempt(catalogHash, '', AudioQuality.standard, useNew: false);
    pushAttempt(catalogHash, '128', AudioQuality.standard, useNew: true);

    final desiredRank = _qualityRank(preferredQuality);
    ResolvedPlayStream? bestOfficial;
    ResolvedPlayStream? fallbackTrial;
    final probedTiers = <AudioQuality>{};
    final discoveredAvail = <AudioQuality>{...?catalogAvail};
    var sawBuyReject = false;

    ResolvedPlayStream finalizeWinner(ResolvedPlayStream winner) {
      final winRank = _qualityRank(winner.quality);
      final merged = <AudioQuality>{
        ...discoveredAvail,
        ..._qualitiesUpTo(winner.quality),
      };
      final honestAvail = merged.where((q) {
        final r = _qualityRank(q);
        if (r <= winRank) return true;
        return !probedTiers.contains(q);
      }).toSet();
      String? capReason;
      if (winRank < desiredRank) {
        capReason = sawBuyReject
            ? '该曲高音质需 VIP / 曲库权限 · 当前以 ${winner.quality.label} 播放'
            : '当前曲目最高支持 ${winner.quality.label}，已自动匹配';
      }
      return ResolvedPlayStream(
        url: winner.url,
        quality: winner.quality,
        isTrial: winner.isTrial,
        durationMs: winner.durationMs,
        headers: winner.headers,
        sourceLabel: winner.sourceLabel,
        availableQualities: honestAvail.isNotEmpty ? honestAvail : {winner.quality},
        qualityCapReason: capReason,
      );
    }

    for (var i = 0; i < attempts.length; i++) {
      final a = attempts[i];
      probedTiers.add(a.label);
      final res = a.useNew
          ? await _fetchPrivUrlOnce(
              song: song,
              hash: a.hash,
              preferredQuality: a.label,
              freePart: false,
            )
          : await _fetchPlayUrlOnce(
              hash: a.hash,
              quality: a.label,
              qualityParamOverride: a.quality,
              albumId: song.albumId,
              albumAudioId: song.mixSongId,
              expectedDurationSec: song.durationSec,
              freePart: false,
            );
      if (res == null) continue;
      if (res.availableQualities != null) {
        discoveredAvail.addAll(res.availableQualities!);
      }
      if (res.isTrial) {
        sawBuyReject = true;
        fallbackTrial ??= res;
        continue;
      }
      final candRank = _qualityRank(res.quality);
      if (bestOfficial == null || candRank > _qualityRank(bestOfficial.quality)) {
        bestOfficial = res;
      }
      final remainingBetter = candRank < desiredRank &&
          attempts.skip(i + 1).any((rem) => _qualityRank(rem.label) > candRank);
      if (candRank >= desiredRank || (!remainingBetter && candRank >= _qualityRank(a.label))) {
        return finalizeWinner(bestOfficial);
      }
    }

    if (bestOfficial != null) {
      return finalizeWinner(bestOfficial);
    }

    // Stage 3: KuGou Concept Edition Official Favorite-Page Unlock (`ppage_id=356753938`)
    final favUnlock = await _fetchPlayUrlOnce(
      hash: catalogHash,
      quality: AudioQuality.standard,
      qualityParamOverride: '',
      albumId: song.albumId,
      albumAudioId: song.mixSongId,
      expectedDurationSec: song.durationSec,
      ppageIdOverride: '356753938',
      freePart: false,
    );
    if (favUnlock != null && !favUnlock.isTrial) {
      return finalizeWinner(favUnlock);
    }

    // Stage 4: Trial fallback (`free_part=1`) for unsubscribed VIP tracks
    if (fallbackTrial != null) return fallbackTrial;
    final trialV5 = await _fetchPlayUrlOnce(
      hash: catalogHash,
      quality: AudioQuality.standard,
      albumId: song.albumId,
      albumAudioId: song.mixSongId,
      expectedDurationSec: song.durationSec,
      freePart: true,
    );
    if (trialV5 != null) return trialV5;

    return _fetchPrivUrlOnce(
      song: song,
      hash: catalogHash,
      preferredQuality: AudioQuality.standard,
      freePart: true,
    );
  }

  static AudioQuality? _parsePrivQualityTag(String raw, {String ext = '', int bitRate = 0}) {
    final q = raw.trim().toLowerCase();
    if (q == 'high' || q == 'hires' || q == 'hi-res' || q == 'viper_atmos' || q == 'viper_tape') {
      return AudioQuality.hiRes;
    }
    if (q == 'flac' || q == 'sq' || q == 'ape' || q == 'viper_clear') {
      return AudioQuality.flac;
    }
    if (q == '320' || q == 'hq') return AudioQuality.high320;
    if (q == '128' || q == 'mp3') return AudioQuality.standard;
    final e = ext.trim().toLowerCase();
    if (e == 'flac' || e == 'ape') return bitRate > 1200 ? AudioQuality.hiRes : AudioQuality.flac;
    if (bitRate >= 300) return AudioQuality.high320;
    if (bitRate > 0) return AudioQuality.standard;
    return null;
  }

  Future<ResolvedPlayStream?> _fetchPrivUrlOnce({
    required Song song,
    required String hash,
    required AudioQuality preferredQuality,
    required bool freePart,
  }) async {
    try {
      final dev = await ensureDeviceIdentity();
      final acc = _activeAccount;
      final uid = int.tryParse(acc?.userid ?? '0') ?? 0;
      final tok = acc?.token ?? '';
      final vipTok = acc?.vipToken ?? '';
      final vipType = (acc?.vipType ?? 0) > 0 ? acc!.vipType : (vipTok.isNotEmpty ? 6 : 0);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final dataMap = <String, dynamic>{
        'area_code': '1',
        'behavior': 'play',
        'qualities': _privUrlQualities,
        'resource': {
          'album_audio_id': song.mixSongId ?? 0,
          'collect_list_id': '3',
          'collect_time': nowMs,
          'hash': hash.toLowerCase(),
          'id': 0,
          'page_id': 1,
          'type': 'audio',
        },
        'token': tok,
        'tracker_param': {
          'all_m': 1,
          'auth': '',
          'is_free_part': freePart ? 1 : 0,
          'key': KugouCrypto.signKey(
            hash: hash.toLowerCase(),
            mid: dev.mid,
            userid: '$uid',
            appid: KugouCrypto.liteAppid,
          ),
          'module_id': 0,
          'need_climax': 1,
          'need_xcdn': 1,
          'open_time': '',
          'pid': '411',
          'pidversion': '3001',
          'priv_vip_type': '6',
          'viptoken': vipTok,
        },
        'userid': '$uid',
        'vip': vipType,
      };
      final res = await _request(
        path: '/v6/priv_url',
        method: 'POST',
        jsonBody: dataMap,
        extraHeaders: {'x-router': 'tracker.kugou.com'},
        ensureValidDfid: true,
      );
      if (res.body.isEmpty) return null;

      final picked = pickPrivSelectionForQuality(
        res.body,
        preferredQuality,
        allowBuy: freePart || preferredQuality == AudioQuality.standard,
      );
      final chosenUrl = picked.url;
      if (chosenUrl.isEmpty) return null;

      final inspectBody = picked.entry.isNotEmpty ? picked.entry : res.body;
      final verified = formatVerifiedQualityTag(
        inspectBody,
        preferredQuality,
        resolvedUrl: chosenUrl,
        expectedDurationSec: song.durationSec,
      );
      final trial = freePart ||
          isTrialSnippet(
            inspectBody,
            song.durationSec,
            quality: verified.quality,
            resolvedUrl: chosenUrl,
          );
      final info = inspectBody['info'] is Map
          ? inspectBody['info'] as Map
          : const {};
      final durRaw = _toInt(
            info['duration'] ??
                inspectBody['timeLength'] ??
                inspectBody['timelength'] ??
                res.body['timeLength'],
          ) ??
          0;
      final durMs = durRaw > 0 && durRaw < 10000 ? durRaw * 1000 : durRaw;
      final avail = extractPrivUrlAvailableQualities(res.body);
      avail.add(verified.quality);
      if (kMeluneKgResolveDebug) {
        debugPrint(
          '[KG-RESOLVE] via=priv_url hash=$hash want=${preferredQuality.label} got=${verified.quality.label} trial=$trial path=${Uri.tryParse(chosenUrl)?.path ?? ''}',
        );
      }

      return ResolvedPlayStream(
        url: chosenUrl,
        quality: verified.quality,
        isTrial: trial,
        durationMs: durMs,
        sourceLabel: verified.sourceTag,
        availableQualities: avail,
      );
    } catch (_) {}
    return null;
  }

  /// Whether `/v5/url` requests are signed with Android params (MUST be `true`:
  /// upstream `song_url.js` `notSign: true` was a no-op typo while `request.js` checks `!notSignature`).
  static const bool signPlayUrlV5Requests = true;

  Future<ResolvedPlayStream?> _fetchPlayUrlOnce({
    required String hash,
    required AudioQuality quality,
    String? qualityParamOverride,
    String? albumId,
    int? albumAudioId,
    int expectedDurationSec = 0,
    String? ppageIdOverride,
    required bool freePart,
  }) async {
    try {
      final qParam = qualityParamOverride ?? quality.apiValue;
      final res = await _request(
        path: '/v5/url',
        method: 'GET',
        params: {
          'album_id': int.tryParse(albumId ?? '0') ?? 0,
          'area_code': 1,
          'hash': hash.toLowerCase(),
          'ssa_flag': 'is_fromtrack',
          'version': 11430,
          'page_id': 967177915,
          if (qParam.isNotEmpty) 'quality': qParam,
          'album_audio_id': albumAudioId ?? 0,
          'behavior': 'play',
          'pid': 411,
          'cmd': 26,
          'pidversion': 3001,
          'IsFreePart': freePart ? 1 : 0,
          'ppage_id': ppageIdOverride ?? '356753938,823673182,967485191',
          'cdnBackup': 1,
          'module': '',
          'clientver': 11430,
        },
        extraHeaders: {'x-router': 'trackercdn.kugou.com'},
        encryptKey: true,
        notSign: !signPlayUrlV5Requests,
        ensureValidDfid: true,
      );
      final urls = _extractUrls(res.body);
      if (urls.isNotEmpty) {
        if (!freePart &&
            quality != AudioQuality.standard &&
            hasBuyFailProcess(res.body)) {
          return null;
        }
        final chosenUrl = urls.first;
        final verified = formatVerifiedQualityTag(
          res.body,
          quality,
          resolvedUrl: chosenUrl,
          expectedDurationSec: expectedDurationSec,
        );
        final trial = freePart ||
            isTrialSnippet(
              res.body,
              expectedDurationSec,
              quality: verified.quality,
              resolvedUrl: chosenUrl,
            );
        final dur = _toInt(res.body['timeLength'] ?? res.body['timelen']) ?? 0;
        final durMs = dur > 0 && dur < 10000 ? dur * 1000 : dur;
        if (kMeluneKgResolveDebug) {
          debugPrint(
            '[KG-RESOLVE] via=v5_url hash=$hash want=${quality.label} got=${verified.quality.label} trial=$trial path=${Uri.tryParse(chosenUrl)?.path ?? ''}',
          );
        }
        return ResolvedPlayStream(
          url: chosenUrl,
          quality: verified.quality,
          isTrial: trial,
          durationMs: durMs,
          sourceLabel: verified.sourceTag,
        );
      }
    } catch (_) {}
    return null;
  }

  Future<SongClimaxRange?> getSongClimax(String hash) async {
    if (hash.isEmpty) return null;
    try {
      final res = await _request(
        baseUrl: 'https://expendablekmrcdn.kugou.com',
        path: '/v1/audio_climax/audio',
        method: 'GET',
        params: {
          'data': jsonEncode([{'hash': hash}]),
        },
      );
      final data = res.body['data'];
      if (data is List && data.isNotEmpty && data.first is Map) {
        final item = data.first as Map;
        final rawStart = _toInt(item['start_time'] ?? item['startTime'] ?? item['climax_start']) ?? 0;
        final rawEnd = _toInt(item['end_time'] ?? item['endTime']) ?? 0;
        final rawLen = _toInt(item['timelength'] ?? item['time_length'] ?? item['duration']) ?? 0;
        if (rawStart > 0) {
          final startMs = rawStart < 1000 ? rawStart * 1000 : rawStart;
          final lenMs = rawLen > 0 ? (rawLen < 600 ? rawLen * 1000 : rawLen) : 28000;
          final endMs = rawEnd > rawStart
              ? (rawEnd < 1000 ? rawEnd * 1000 : rawEnd)
              : startMs + lenMs;
          return SongClimaxRange(startMs: startMs, endMs: endMs);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<ParsedLyrics> fetchSongLyrics(Song song) async {
    try {
      final cleanTitle = stripAudioExtension(song.title)
          .replaceAll(RegExp(r'\s*[\(（\[【][^\)）\]】]*[\)）\]】]'), '')
          .trim();
      final cleanArtist = stripAudioExtension(song.artist);
      final primaryKw = '$cleanArtist - ${stripAudioExtension(song.title)}'.trim();
      final fallbackKw = '$cleanArtist - ${cleanTitle.isNotEmpty ? cleanTitle : stripAudioExtension(song.title)}'.trim();
      final durMs = song.durationSec * 1000;

      final candidates = <Map<String, dynamic>>[];
      final seenCand = <String>{};

      void collectCandidates(dynamic rawList) {
        if (rawList is! List) return;
        for (final item in rawList) {
          if (item is! Map) continue;
          final id = (item['id'] ?? '').toString().trim();
          final key = (item['accesskey'] ?? '').toString().trim();
          if (id.isEmpty || key.isEmpty || !seenCand.add('$id:$key')) continue;
          candidates.add(Map<String, dynamic>.from(item));
        }
      }

      // Strategy 1: KuGou v1/search — query `man=yes` FIRST to receive the full
      // official human-translated KRC candidate list (Fixes #159!), falling back to `man=no`.
      for (final manFlag in ['yes', 'no']) {
        final v1Res = await _request(
          baseUrl: 'https://lyrics.kugou.com',
          path: '/v1/search',
          method: 'GET',
          clearDefaultParams: true,
          notSign: true,
          params: {
            'album_audio_id': song.mixSongId ?? 0,
            'appid': KugouCrypto.liteAppid,
            'clientver': KugouCrypto.liteClientver,
            'duration': durMs,
            'hash': song.hash,
            'keyword': primaryKw,
            'lrctxt': 1,
            'man': manFlag,
          },
        );
        collectCandidates(v1Res.body['candidates']);
        if (candidates.isNotEmpty) break;
      }

      // Strategy 2: KuGou classic /search fallback (hash + clean title + title-only)
      if (candidates.isEmpty) {
        for (final attempt in [
          (hash: song.hash, kw: primaryKw, dur: durMs),
          (hash: '', kw: primaryKw, dur: durMs),
          if (fallbackKw != primaryKw) (hash: '', kw: fallbackKw, dur: 0),
          if (cleanTitle.isNotEmpty) (hash: '', kw: cleanTitle, dur: 0),
        ]) {
          final res = await _request(
            baseUrl: 'https://lyrics.kugou.com',
            path: '/search',
            method: 'GET',
            clearDefaultParams: true,
            notSign: true,
            params: {
              'ver': 1,
              'man': 'yes',
              'client': 'pc',
              'keyword': attempt.kw,
              'duration': attempt.dur,
              if (attempt.hash.isNotEmpty) 'hash': attempt.hash,
            },
          );
          collectCandidates(res.body['candidates']);
          if (candidates.isNotEmpty) break;
        }
      }

      if (candidates.isEmpty) return ParsedLyrics.empty;

      // Prioritize true word-by-word KRC candidates (krctype == 2) + highest match score!
      candidates.sort((a, b) {
        final aIsKrc = (_toInt(a['krctype']) ?? 0) == 2 ? 1 : 0;
        final bIsKrc = (_toInt(b['krctype']) ?? 0) == 2 ? 1 : 0;
        if (aIsKrc != bIsKrc) return bIsKrc.compareTo(aIsKrc);
        final aScore = _toInt(a['score']) ?? 0;
        final bScore = _toInt(b['score']) ?? 0;
        return bScore.compareTo(aScore);
      });

      ParsedLyrics? bestKrc;
      ParsedLyrics? fallbackLrc;
      var extraCompatScanned = 0;

      for (final raw in candidates.take(5)) {
        final candDur = _toInt(raw['duration']) ?? 0;
        final durationCompatible =
            durMs <= 0 || candDur <= 0 || (candDur - durMs).abs() <= 6000;
        if (bestKrc != null) {
          if (!durationCompatible) continue;
          if (extraCompatScanned >= 4) break;
          extraCompatScanned++;
        }

        final id = (raw['id'] ?? '').toString();
        final accessKey = (raw['accesskey'] ?? '').toString();
        // Match v2.9.1 lyric.js: signed Android /download returns real `krc1` word-by-word KRC!
        // Fallback to unsigned PC /download for krc, then lrc only if krc unavailable.
        final attempts = <({String fmt, String client, bool signed})>[
          (fmt: 'krc', client: 'android', signed: true),
          (fmt: 'krc', client: 'pc', signed: false),
          (fmt: 'lrc', client: 'android', signed: true),
          (fmt: 'lrc', client: 'pc', signed: false),
        ];

        ParsedLyrics? candParsed;
        for (final att in attempts) {
          final dlRes = await _request(
            baseUrl: 'https://lyrics.kugou.com',
            path: '/download',
            method: 'GET',
            clearDefaultParams: !att.signed,
            notSign: !att.signed,
            encryptType: 'android',
            params: {
              'ver': 1,
              'client': att.client,
              'id': id,
              'accesskey': accessKey,
              'fmt': att.fmt,
              'charset': 'utf8',
            },
          );
          final content = (dlRes.body['content'] ?? '').toString().trim();
          if (content.isEmpty) continue;
          String decoded;
          try {
            // decodeKrcBase64 inspects `krc1` magic bytes (0x6b 0x72 0x63 0x31)
            // and transparently falls back to UTF-8 if payload is plain LRC.
            decoded = KrcParser.decodeKrcBase64(content);
          } catch (_) {
            continue;
          }
          final parsed = KrcParser.parseAuto(
            decoded,
            sourceLabel: att.fmt == 'krc' ? '酷狗逐字 KRC' : '酷狗原版 LRC',
          );
          if (parsed.lines.isEmpty) continue;
          candParsed = parsed;
          if (parsed.isWordByWord || att.fmt == 'lrc') break;
        }

        if (candParsed == null) continue;

        if (candParsed.isWordByWord) {
          if (candParsed.hasTranslation) {
            var winner = candParsed;
            if (bestKrc != null &&
                !winner.hasRomanization &&
                bestKrc.hasRomanization) {
              winner = KrcParser.mergeSecondaryFieldFuzzy(
                winner,
                bestKrc,
                mergeTranslation: false,
                mergeRomanization: true,
              );
            }
            return winner;
          }
          if (bestKrc == null) {
            bestKrc = candParsed;
            if (!KrcParser.looksForeignLanguageLyrics(bestKrc)) {
              return bestKrc;
            }
          } else if (!bestKrc.hasRomanization && candParsed.hasRomanization) {
            bestKrc = KrcParser.mergeSecondaryFieldFuzzy(
              bestKrc,
              candParsed,
              mergeTranslation: false,
              mergeRomanization: true,
            );
          }
        } else {
          if (bestKrc != null && candParsed.hasTranslation) {
            final merged = KrcParser.mergeSecondaryFieldFuzzy(
              bestKrc,
              candParsed,
              mergeTranslation: true,
              mergeRomanization:
                  !bestKrc.hasRomanization && candParsed.hasRomanization,
            );
            if (merged.hasTranslation) return merged;
          }
          if (fallbackLrc == null ||
              (!fallbackLrc.hasTranslation && candParsed.hasTranslation)) {
            fallbackLrc = candParsed;
          }
        }
      }

      ParsedLyrics? result = bestKrc ?? fallbackLrc;
      if (result != null && result.lines.isNotEmpty) {
        if (!result.hasTranslation &&
            KrcParser.looksForeignLanguageLyrics(result)) {
          final neDonor = await _fetchNeteaseTranslationLyrics(song);
          if (neDonor != null && neDonor.lines.isNotEmpty) {
            result = KrcParser.mergeSecondaryFieldFuzzy(
              result,
              neDonor,
              mergeTranslation: true,
              mergeRomanization:
                  !result.hasRomanization && neDonor.hasRomanization,
              toleranceMs: 450,
            );
          }
        }
        return result;
      }
    } catch (_) {}
    return ParsedLyrics.empty;
  }

  /// Silent NetEase Cloud Music Chinese translation donor for foreign/Cantonese tracks
  /// when KuGou KRC candidates lack translation (Fixes #159 while keeping KRC words 100%).
  Future<ParsedLyrics?> _fetchNeteaseTranslationLyrics(Song song) async {
    try {
      final cleanTitle = stripAudioExtension(song.title)
          .replaceAll(RegExp(r'\s*[\(（\[【][^\)）\]】]*[\)）\]】]'), '')
          .trim();
      final cleanArtist = stripAudioExtension(song.artist).trim();
      final query = [
        if (cleanTitle.isNotEmpty) cleanTitle else stripAudioExtension(song.title).trim(),
        if (cleanArtist.isNotEmpty) cleanArtist,
      ].join(' ').trim();
      if (query.isEmpty) return null;

      Future<Map<String, dynamic>?> fetchJson(Uri uri) async {
        final req = await _http.getUrl(uri).timeout(const Duration(seconds: 5));
        req.headers.set(
          'User-Agent',
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
        );
        req.headers.set('Referer', 'https://music.163.com/');
        final resp = await req.close().timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) return null;
        final bytes = await resp
            .fold<List<int>>(<int>[], (acc, c) => acc..addAll(c))
            .timeout(const Duration(seconds: 5));
        final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
        return decoded is Map<String, dynamic> ? decoded : null;
      }

      final searchUri = Uri.https('music.163.com', '/api/search/get/web', {
        's': query,
        'type': '1',
        'offset': '0',
        'limit': '5',
      });
      final searchJson = await fetchJson(searchUri);
      final rawSongs = (searchJson?['result'] is Map)
          ? (searchJson!['result'] as Map)['songs']
          : null;
      if (rawSongs is! List || rawSongs.isEmpty) return null;

      final targetDurMs = song.durationSec * 1000;
      Map? bestSong;
      var bestDelta = 1 << 30;
      for (final item in rawSongs) {
        if (item is! Map) continue;
        final sid = _toInt(item['id']) ?? 0;
        if (sid <= 0) continue;
        final sDur = _toInt(item['duration']) ?? 0;
        if (targetDurMs <= 0 || sDur <= 0) {
          bestSong ??= item;
          continue;
        }
        final delta = (sDur - targetDurMs).abs();
        if (delta < bestDelta) {
          bestDelta = delta;
          bestSong = item;
        }
      }
      if (bestSong == null) return null;
      if (targetDurMs > 0 && bestDelta < (1 << 30) && bestDelta > 15000) {
        return null;
      }

      final songId = _toInt(bestSong['id']) ?? 0;
      if (songId <= 0) return null;

      final lyricUri = Uri.https('music.163.com', '/api/song/lyric/new', {
        'id': '$songId',
        'cp': 'false',
        'tv': '0',
        'lv': '0',
        'rv': '0',
        'kv': '0',
        'yv': '0',
        'ytv': '0',
        'yrv': '0',
      });
      final lyricJson = await fetchJson(lyricUri);
      if (lyricJson == null) return null;

      String pickLyricField(String key) {
        final node = lyricJson[key];
        if (node is Map) {
          return (node['lyric'] ?? '').toString().trim();
        }
        return '';
      }

      final rawTrans = pickLyricField('tlyric').isNotEmpty
          ? pickLyricField('tlyric')
          : pickLyricField('ytlrc');
      final rawRoma = pickLyricField('romalrc').isNotEmpty
          ? pickLyricField('romalrc')
          : pickLyricField('yromalrc');
      if (rawTrans.isEmpty && rawRoma.isEmpty) return null;

      final donorLines = <LyricLine>[];
      var hasTrans = false;
      var hasRoma = false;

      if (rawTrans.isNotEmpty) {
        final parsedTrans = KrcParser.parseAuto(rawTrans, sourceLabel: '网易云译文');
        for (final line in parsedTrans.lines) {
          final text = line.text.trim();
          if (text.isEmpty || text == '//') continue;
          hasTrans = true;
          donorLines.add(
            LyricLine(
              startMs: line.startMs,
              endMs: line.endMs,
              text: '',
              translation: text,
            ),
          );
        }
      }

      if (rawRoma.isNotEmpty) {
        final parsedRoma = KrcParser.parseAuto(rawRoma, sourceLabel: '网易云音译');
        for (final line in parsedRoma.lines) {
          final text = line.text.trim();
          if (text.isEmpty || text == '//') continue;
          hasRoma = true;
          donorLines.add(
            LyricLine(
              startMs: line.startMs,
              endMs: line.endMs,
              text: '',
              romanization: text,
            ),
          );
        }
      }

      if (donorLines.isEmpty) return null;
      return ParsedLyrics(
        lines: donorLines,
        isWordByWord: false,
        hasTranslation: hasTrans,
        hasRomanization: hasRoma,
        sourceLabel: '网易云译文',
      );
    } catch (_) {
      return null;
    }
  }

  /// KuGou Comment Floor Replies (`POST /mcomment/v1/hot_replylist`) — 二级楼中楼评论展开!
  Future<({List<SongComment> replies, int total, bool hasMore})> getCommentFloorReplies({
    required String specialId,
    required String tid,
    int? mixSongId,
    int page = 1,
    int pageSize = 25,
  }) async {
    if (specialId.trim().isEmpty || tid.trim().isEmpty) {
      return (replies: const <SongComment>[], total: 0, hasMore: false);
    }
    try {
      final res = await _request(
        path: '/mcomment/v1/hot_replylist',
        method: 'POST',
        params: {
          'childrenid': specialId.trim(),
          'need_show_image': 1,
          'p': page,
          'pagesize': pageSize,
          'show_classify': 1,
          'show_hotword_list': 1,
          'code': 'fc4be23b4e972707f36b8a828a93ba8a',
          'tid': tid.trim(),
          if (mixSongId != null && mixSongId > 0) 'mixsongid': mixSongId,
        },
      );
      final parsed = _parseCommentListPayload(res.body, page: page);
      return (
        replies: parsed.comments,
        total: parsed.total,
        hasMore: parsed.comments.length >= pageSize,
      );
    } catch (_) {
      return (replies: const <SongComment>[], total: 0, hasMore: false);
    }
  }

  Future<({List<SongComment> comments, int total, List<({String word, int count})> hotwords, String specialId})> getSongComments(
    int mixSongId, {
    int page = 1,
    int pageSize = 25,
  }) async {
    if (mixSongId <= 0) {
      return (
        comments: const <SongComment>[],
        total: 0,
        hotwords: const <({String word, int count})>[],
        specialId: '',
      );
    }
    try {
      final res = await _request(
        path: '/mcomment/v1/cmtlist',
        method: 'POST',
        params: {
          'ver': 6,
          'mixsongid': mixSongId,
          'need_show_image': 1,
          'p': page,
          'pagesize': pageSize,
          'show_classify': 1,
          'show_hotword_list': 1,
          'extdata': '0',
          'code': 'fc4be23b4e972707f36b8a828a93ba8a',
        },
      );
      return _parseCommentListPayload(res.body, page: page);
    } catch (_) {
      return (
        comments: const <SongComment>[],
        total: 0,
        hotwords: const <({String word, int count})>[],
        specialId: '',
      );
    }
  }

  Future<({List<SongComment> comments, int total, List<({String word, int count})> hotwords, String specialId})>
      getSongCommentsRanked(
    int mixSongId, {
    required String mode, // 'hot' | 'newest'
    int page = 1,
    int pageSize = 25,
  }) async {
    if (mixSongId <= 0) {
      return (
        comments: const <SongComment>[],
        total: 0,
        hotwords: const <({String word, int count})>[],
        specialId: '',
      );
    }
    try {
      final path = mode == 'newest' ? '/mcomment/r/v1/rank/newest' : '/mcomment/r/v1/rank/topliked';
      final res = await _request(
        path: path,
        method: 'POST',
        params: {
          'ver': 6,
          'mixsongid': mixSongId,
          'need_show_image': 1,
          'p': page,
          'pagesize': pageSize,
          'extdata': '0',
          'code': 'fc4be23b4e972707f36b8a828a93ba8a',
        },
      );
      return _parseCommentListPayload(res.body, page: page);
    } catch (_) {
      return (
        comments: const <SongComment>[],
        total: 0,
        hotwords: const <({String word, int count})>[],
        specialId: '',
      );
    }
  }

  Future<({List<SongComment> comments, int total, List<({String word, int count})> hotwords, String specialId})>
      getSongCommentsByHotword(
    int mixSongId,
    String hotword, {
    int page = 1,
    int pageSize = 25,
  }) async {
    if (mixSongId <= 0 || hotword.trim().isEmpty) {
      return (
        comments: const <SongComment>[],
        total: 0,
        hotwords: const <({String word, int count})>[],
        specialId: '',
      );
    }
    try {
      final res = await _request(
        path: '/mcomment/v1/get_hot_word',
        method: 'POST',
        params: {
          'mixsongid': mixSongId,
          'need_show_image': 1,
          'p': page,
          'pagesize': pageSize,
          'hot_word': hotword.trim(),
          'extdata': '0',
          'code': 'fc4be23b4e972707f36b8a828a93ba8a',
        },
      );
      return _parseCommentListPayload(res.body, page: page);
    } catch (_) {
      return (
        comments: const <SongComment>[],
        total: 0,
        hotwords: const <({String word, int count})>[],
        specialId: '',
      );
    }
  }

  ({List<SongComment> comments, int total, List<({String word, int count})> hotwords, String specialId})
      _parseCommentListPayload(Map<String, dynamic> body, {required int page}) {
    final dataMap = body['data'];
    final root = (dataMap is Map && (dataMap['list'] is List || dataMap['weightList'] is List))
        ? dataMap
        : body;
    final hotList = page == 1 && root['weightList'] is List ? root['weightList'] as List : const [];
    final mainList = root['list'] is List ? root['list'] as List : const [];
    final fallbackSpecialId =
        (root['childrenid'] ?? root['special_child_id'] ?? root['special_id'] ?? '').toString().trim();
    final seen = <String>{};
    final out = <SongComment>[];

    void addAll(List src, bool hot) {
      for (final r in src) {
        if (r is! Map) continue;
        final id = (r['id'] ?? r['cid'] ?? '').toString().trim();
        final content = (r['content'] ?? '').toString().trim();
        if (id.isEmpty || content.isEmpty || !seen.add(id)) continue;
        final likeObj = r['like'];
        final likes = likeObj is Map
            ? (_toInt(likeObj['likenum'] ?? likeObj['count']) ?? 0)
            : (_toInt(r['like_num'] ?? r['likenum']) ?? 0);
        final liked = likeObj is Map
            ? (likeObj['haslike'] == 1 || likeObj['haslike'] == true || likeObj['islike'] == 1)
            : (r['haslike'] == 1 || r['is_like'] == true);
        final spId = (r['special_child_id'] ?? r['childrenid'] ?? fallbackSpecialId).toString().trim();
        out.add(
          SongComment(
            id: id,
            tid: (r['tid'] ?? id).toString(),
            specialId: spId,
            userName: (r['user_name'] ?? r['nickname'] ?? '乐迷').toString(),
            avatarUrl: fixCoverUrl(_pickOrDeep((r['user_pic'] ?? r['avatar'] ?? '').toString(), r), 150),
            content: content,
            likeCount: likes,
            liked: liked,
            replyCount: _toInt(r['reply_num'] ?? r['reply_count']) ?? 0,
            replyToUser: (r['puser'] ?? r['reply_user_name'] ?? '').toString().trim(),
            location: (r['location'] ?? r['ip_location'] ?? '').toString().trim(),
            isVip: (_toInt(r['vip_type']) ?? 0) > 0 || r['is_vip'] == true,
            timeLabel: (r['addtime'] ?? '').toString(),
            isHot: hot,
          ),
        );
      }
    }

    addAll(hotList, true);
    addAll(mainList, false);

    final hotwords = <({String word, int count})>[];
    final hwRaw = root['hot_word_list'] ?? root['hotword_list'] ?? root['hotwords'] ?? root['hot_words'];
    if (hwRaw is List) {
      for (final item in hwRaw) {
        if (item is Map) {
          final w = (item['content'] ?? item['hot_word'] ?? item['word'] ?? item['name'] ?? '').toString().trim();
          final c = _toInt(item['count'] ?? item['num']) ?? 0;
          if (w.isNotEmpty) hotwords.add((word: w, count: c));
        } else if (item is String && item.trim().isNotEmpty) {
          hotwords.add((word: item.trim(), count: 0));
        }
      }
    }

    final total = _toInt(root['count']) ?? out.length;
    final resolvedSpecialId = fallbackSpecialId.isNotEmpty
        ? fallbackSpecialId
        : (out.isNotEmpty ? out.first.specialId : '');
    return (comments: out, total: total, hotwords: hotwords, specialId: resolvedSpecialId);
  }

  Future<({bool ok, String message})> replySongComment({
    required Song song,
    required String specialId,
    required String tid,
    required String content,
    String replyUserName = '',
    String replyContent = '',
  }) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return (ok: false, message: '请先登录酷狗账号');
    final text = content.trim();
    if (text.isEmpty || specialId.isEmpty || tid.isEmpty) {
      return (ok: false, message: '回复内容或参数不完整');
    }
    final dev = await ensureDeviceIdentity();
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final fullText = replyUserName.isNotEmpty && replyContent.isNotEmpty
        ? '$text//@$replyUserName:$replyContent'
        : text;
    try {
      final res = await _request(
        path: '/index.php',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'r': 'commentsv2/reply',
          'code': 'fc4be23b4e972707f36b8a828a93ba8a',
          'childrenid': specialId,
          'childrenname': '${song.artist} - ${song.title}',
          'kugouid': acc.userid,
          'ver': 6,
          'clienttoken': acc.token,
          'appid': KugouCrypto.liteAppid,
          'clientver': KugouCrypto.liteClientver,
          'mid': dev.mid,
          'clienttime': nowSec,
          'key': KugouCrypto.signParamsKey('$nowSec'),
          'uuid': '-',
          'dfid': dev.dfid.isNotEmpty ? dev.dfid : '-',
          'tid': tid,
          'pid': 0,
          'is_t': 1,
          'content': fullText,
        },
        extraHeaders: {'x-router': 'm.comment.service.kugou.com'},
      );
      final ok = _toInt(res.body['status']) == 1 || _toInt(res.body['err_code'] ?? res.body['error_code']) == 0;
      return (ok: ok, message: ok ? '回复已发送' : (res.body['msg'] ?? res.body['error'] ?? '回复失败').toString());
    } catch (_) {
      return (ok: false, message: '回复发送失败');
    }
  }

  /// Official KuGou Style FM Stations matching v2.9.1 (`fm_recommend` -> `fm_class` -> `yueku_fm`).
  Future<List<FmStationItem>> getFmStations() async {
    final dev = await ensureDeviceIdentity();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final acc = _activeAccount;
    final uid = int.tryParse(acc?.userid ?? '') ?? 0;
    final seen = <String>{};
    final out = <FmStationItem>[];

    void collectStation(Map item, {String fallbackCat = '精选'}) {
      final id = (item['fmid'] ?? item['fm_id'] ?? item['id'] ?? '').toString().trim();
      final name = (item['fmname'] ?? item['fm_name'] ?? item['name'] ?? '').toString().trim();
      if (id.isEmpty || name.isEmpty || !seen.add(id)) return;
      final cat = (item['classname'] ?? item['class_name'] ?? fallbackCat).toString().trim();
      final rawCover = (item['imgurl'] ?? item['imgUrl'] ?? item['banner'] ?? item['cover'] ?? '').toString();
      out.add(
        FmStationItem(
          id: id,
          name: name,
          subtitle: (item['description'] ?? item['intro'] ?? (cat.isNotEmpty ? '$cat · 风格电台' : '精选风格电台')).toString().trim(),
          coverUrl: fixCoverUrl(_pickOrDeep(rawCover, item), 320),
          category: cat.isNotEmpty ? cat : '精选',
          fmType: _toInt(item['fmtype'] ?? item['fm_type'] ?? item['type']) ?? 2,
        ),
      );
    }

    void parsePayload(dynamic root) {
      if (root is List) {
        for (final item in root) {
          if (item is! Map) continue;
          final nested = item['fm_list'] ?? item['fms'] ?? item['list'];
          if (nested is List) {
            final groupCat = (item['classname'] ?? item['class_name'] ?? item['name'] ?? '精选').toString().trim();
            for (final sub in nested) {
              if (sub is Map) collectStation(sub, fallbackCat: groupCat);
            }
          } else {
            collectStation(item);
          }
        }
        return;
      }
      if (root is Map) {
        for (final key in const ['info', 'list', 'class_list', 'fm_list', 'data']) {
          if (root[key] != null) parsePayload(root[key]);
        }
      }
    }

    // 1. Primary official route matching v2.9.1 `/fm/recommend` (`POST /v1/rcmd_list`)
    try {
      final res = await _request(
        path: '/v1/rcmd_list',
        method: 'POST',
        jsonBody: {
          'appid': KugouCrypto.liteAppid,
          'clientver': KugouCrypto.liteClientver,
          'clienttime': nowMs,
          'mid': dev.mid,
          'key': KugouCrypto.signParamsKey(nowMs),
          'rcmdsongcount': 1,
          'level': 0,
          'area_code': 1,
          'get_tracker': 1,
          'uid': uid,
        },
        extraHeaders: {'x-router': 'fm.service.kugou.com'},
      );
      parsePayload(res.body['data']);
    } catch (_) {}

    // 2. Supplement/Fallback matching v2.9.1 `/fm/class` (`POST /v1/class_fm_song`)
    if (out.length < 6) {
      try {
        final res = await _request(
          path: '/v1/class_fm_song',
          method: 'POST',
          jsonBody: {
            'kguid': uid,
            'clienttime': nowMs,
            'mid': dev.mid,
            'platform': 'android',
            'clientver': KugouCrypto.liteClientver,
            'uid': uid,
            'get_tracker': 1,
            'key': KugouCrypto.signParamsKey(nowMs),
            'appid': KugouCrypto.liteAppid,
          },
          extraHeaders: {'x-router': 'fm.service.kugou.com'},
        );
        parsePayload(res.body['data']);
      } catch (_) {}
    }

    // 3. Secondary Fallback matching v2.9.1 `/yueku/fm` (`GET /v1/time_fm_info`)
    if (out.isEmpty) {
      try {
        final res = await _request(
          path: '/v1/time_fm_info',
          method: 'GET',
          params: {
            'operator': 7,
            'plat': 0,
            'type': 11,
            'area_code': 1,
            'req_multi': 1,
          },
          extraHeaders: {'x-router': 'fm.service.kugou.com'},
        );
        parsePayload(res.body['data']);
      } catch (_) {}
    }

    return out.take(36).toList();
  }

  /// Resolve KuGou Cloud Magic Single-Track Effects (`piano / vocal / accompany / subwoofer / ancient / surnay / dj`).
  /// Matches MELUNE v2.9.1 `kugouEngine.ts:/song/url/magic` 1:1: Standard Android anonymous `appid=1005`
  /// (`clientver=11430`, `pid=2`, `x-router: trackercdn.kugou.com`) signed with Standard Android `signKey`
  /// and `signatureAndroidParams` — NEVER mixing lite `appid=3116` `token/userid` (avoids KuGou SSA rejection!).
  Future<ResolvedPlayStream?> resolveSongEffectUrl(Song song, String effectId) async {
    final cleanId = effectId.trim().toLowerCase();
    if (cleanId.isEmpty || cleanId == 'off') return null;
    final spec = switch (cleanId) {
      'accompany' || 'instrumental' => (api: 'acappella', trackIdx: 0, label: '伴奏'),
      'vocal' || 'acappella' => (api: 'acappella', trackIdx: 1, label: '人声'),
      'piano' => (api: 'piano', trackIdx: -1, label: '钢琴'),
      'subwoofer' => (api: 'subwoofer', trackIdx: -1, label: '骨笛'),
      'ancient' || 'ukulele' => (api: 'ancient', trackIdx: -1, label: '尤克里里'),
      'surnay' || 'suona' => (api: 'surnay', trackIdx: -1, label: '唢呐'),
      'dj' => (api: 'dj', trackIdx: -1, label: 'DJ'),
      _ => null,
    };
    if (spec == null) return null;

    final hashes = <String>[];
    for (final h in [song.hash, song.hash320, song.hashFlac]) {
      final t = (h ?? '').trim().toLowerCase();
      if (t.isNotEmpty && !hashes.contains(t)) hashes.add(t);
    }
    if (hashes.isEmpty) return null;

    final dev = await ensureDeviceIdentity();
    final dfid = (dev.dfid.isNotEmpty && dev.dfid != '-')
        ? dev.dfid
        : KugouCrypto.randomHex(24);
    final albumIdInt = int.tryParse((song.albumId ?? '').trim()) ?? 0;
    final albumAudioId = song.mixSongId ?? 0;
    final clienttime = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    for (final hash in hashes) {
      // Strategy 1 (Primary): Exact Standard Android anonymous appid=1005 request (`kugouEngine.ts:621`)
      try {
        final stdParams = <String, dynamic>{
          'dfid': dfid,
          'mid': dev.mid,
          'uuid': '-',
          'appid': KugouCrypto.stdAppid,
          'clientver': 11430,
          'clienttime': clienttime,
          'album_id': albumIdInt,
          'area_code': 1,
          'hash': hash,
          'ssa_flag': 'is_fromtrack',
          'version': 11430,
          'page_id': 151369488,
          'quality': 'magic_${spec.api}',
          'album_audio_id': albumAudioId,
          'behavior': 'play',
          'pid': 2,
          'cmd': 26,
          'pidversion': 3001,
          'IsFreePart': 0,
          'ppage_id': '463467626,350369493,788954147',
          'cdnBackup': 1,
          'module': '',
        };
        stdParams['key'] = KugouCrypto.signKey(
          hash: hash,
          mid: dev.mid,
          userid: '0',
          appid: KugouCrypto.stdAppid,
          isLite: false,
        );
        stdParams['signature'] = KugouCrypto.signatureAndroidParams(
          stdParams,
          isLite: false,
        );

        final res = await _request(
          path: '/v5/url',
          method: 'GET',
          params: stdParams,
          clearDefaultParams: true,
          extraHeaders: {
            'x-router': 'trackercdn.kugou.com',
            'dfid': dfid,
            'mid': dev.mid,
          },
          encryptKey: false,
          notSign: true,
        );
        final urls = _extractUrls(res.body);
        if (urls.isNotEmpty) {
          return ResolvedPlayStream(
            url: urls.first,
            quality: AudioQuality.high320,
            audioTrackIndex: spec.trackIdx,
            sourceLabel: '魔法音效·${spec.label}',
          );
        }
      } catch (_) {}

      // Strategy 2 (Fallback): Signed Lite request (pid=411)
      try {
        final res = await _request(
          path: '/v5/url',
          method: 'GET',
          params: {
            'album_id': albumIdInt,
            'area_code': 1,
            'hash': hash,
            'ssa_flag': 'is_fromtrack',
            'version': 11430,
            'clientver': 11430,
            'page_id': 967177915,
            'quality': 'magic_${spec.api}',
            'album_audio_id': albumAudioId,
            'behavior': 'play',
            'pid': 411,
            'cmd': 26,
            'pidversion': 3001,
            'IsFreePart': 0,
            'ppage_id': '356753938,823673182,967485191',
            'cdnBackup': 1,
            'module': '',
          },
          extraHeaders: {'x-router': 'trackercdn.kugou.com'},
          encryptKey: true,
          notSign: false,
          ensureValidDfid: true,
        );
        final urls = _extractUrls(res.body);
        if (urls.isNotEmpty) {
          return ResolvedPlayStream(
            url: urls.first,
            quality: AudioQuality.high320,
            audioTrackIndex: spec.trackIdx,
            sourceLabel: '魔法音效·${spec.label}',
          );
        }
      } catch (_) {}
    }
    return null;
  }

  static String _pickIrsUrl(Map raw) {
    final p = (raw['sound'] ?? '').toString().trim();
    if (p.startsWith('http')) return p;
    final bk = raw['sound_bk'];
    if (bk is List) {
      for (final u in bk) {
        final s = u?.toString().trim() ?? '';
        if (s.startsWith('http')) return s;
      }
    }
    return '';
  }

  Future<List<SpatialEffectItem>> getArtistSpatialEffects({int page = 1, int pageSize = 30}) async {
    try {
      final res = await _request(
        baseUrl: 'http://mobilecdngz.kugou.com',
        path: '/api/v3/sound/list',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'plat': 2,
          'version': 12460,
          'apiver': 2,
          'sort': 1,
          'pagesize': pageSize,
          'page': page,
          'classify': 1,
        },
      );
      final rows = res.body['data'];
      if (rows is! List) return const [];
      final out = <SpatialEffectItem>[];
      for (final r in rows.whereType<Map>()) {
        final irs = _pickIrsUrl(r);
        if (irs.isEmpty || r['id'] == null) continue;
        out.add(
          SpatialEffectItem(
            id: 'artist_${r['id']}',
            name: (r['name'] ?? '艺人调音').toString().trim(),
            subtitle: (r['intro'] ?? '').toString().trim(),
            author: (r['singername'] ?? r['author'] ?? '官方调音').toString().trim(),
            iconUrl: fixCoverUrl(_pickOrDeep((r['icon_url'] ?? r['author_header'] ?? '').toString(), r), 240),
            irsUrl: irs,
            useCount: _toInt(r['user_count']) ?? 0,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<SpatialEffectItem>> getMarketplaceSpatialEffects({
    int sort = 2,
    int page = 1,
    int pageSize = 30,
  }) async {
    try {
      final res = await _request(
        baseUrl: 'http://mobilecdngz.kugou.com',
        path: '/api/v3/sound/list',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'plat': 2,
          'version': 12460,
          'apiver': 2,
          'classify': 3,
          'sort': sort,
          'page': page,
          'pagesize': pageSize,
        },
      );
      final rows = res.body['data'];
      if (rows is! List) return const [];
      final out = <SpatialEffectItem>[];
      for (final r in rows.whereType<Map>()) {
        final irs = _pickIrsUrl(r);
        if (irs.isEmpty || r['id'] == null) continue;
        out.add(
          SpatialEffectItem(
            id: 'market_${r['id']}',
            name: (r['name'] ?? '空间音效').toString().trim(),
            subtitle: (r['intro'] ?? '').toString().trim(),
            author: (r['author'] ?? '社区创作者').toString().trim(),
            iconUrl: fixCoverUrl(_pickOrDeep((r['author_header'] ?? r['icon_url'] ?? '').toString(), r), 240),
            irsUrl: irs,
            useCount: _toInt(r['user_count']) ?? 0,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<HeadphoneBrandItem>> getHeadphoneBrands({int page = 1, int pageSize = 80}) async {
    try {
      final res = await _request(
        baseUrl: 'http://mobilecdngz.kugou.com',
        path: '/api/v5/earphone/get_brand',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {'sort': 1, 'page': page, 'pagesize': pageSize},
      );
      final data = res.body['data'];
      final rows = data is Map ? data['list'] : null;
      if (rows is! List) return const [];
      return rows
          .whereType<Map>()
          .map(
            (r) => HeadphoneBrandItem(
              id: (r['brand_id'] ?? '').toString(),
              name: (r['brand'] ?? '').toString().trim(),
              iconUrl: fixCoverUrl(_pickOrDeep((r['logo'] ?? '').toString(), r), 180),
            ),
          )
          .where((b) => b.id.isNotEmpty && b.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<HeadphoneModelItem>> getHeadphoneModels(String brandId, {int page = 1, int pageSize = 40}) async {
    try {
      final res = await _request(
        baseUrl: 'http://mobilecdngz.kugou.com',
        path: '/api/v5/earphone/get_model',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {'brand_id': int.tryParse(brandId) ?? 0, 'page': page, 'pagesize': pageSize},
      );
      final data = res.body['data'];
      final rows = data is Map ? data['list'] : null;
      if (rows is! List) return const [];
      final out = <HeadphoneModelItem>[];
      for (final r in rows.whereType<Map>()) {
        final sound = r['sound'];
        final irs = sound is Map ? _pickIrsUrl(sound) : '';
        if (irs.isEmpty) continue;
        out.add(
          HeadphoneModelItem(
            id: 'hp_${r['model_id']}',
            name: (r['model'] ?? '').toString().trim(),
            brandName: (r['brand_name'] ?? '').toString().trim(),
            irsUrl: irs,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> callPluginRoute(
    String route,
    Map<String, dynamic> params, {
    AccountProfile? authOverride,
  }) async {
    final norm = route.startsWith('/') ? route : '/$route';
    final acc = authOverride ?? _activeAccount;
    final dev = await ensureDeviceIdentity();

    Future<Map<String, dynamic>> teamReq(String path, {required String method, Map<String, dynamic>? extraParams, Map<String, dynamic>? bodyMap}) async {
      if (acc == null || !acc.isLoggedIn) {
        return {'status': 401, 'body': {'status': 0, 'msg': '请先登录酷狗账号'}};
      }
      final encToken = 'h5${KugouCrypto.rsaEncryptRawHex('moc.uoguk.59::${acc.token}').toUpperCase()}';
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final q = <String, dynamic>{
        'srcappid': KugouCrypto.srcAppid,
        'clientver': KugouCrypto.liteClientver,
        'clienttime': nowMs,
        'mid': dev.mid,
        'uuid': '-',
        'dfid': dev.dfid.isNotEmpty ? dev.dfid : '-',
        'appid': KugouCrypto.liteAppid,
        'userid': int.tryParse(acc.userid) ?? 0,
        'token': encToken,
        ...?extraParams,
      };
      final bodyStr = bodyMap != null ? jsonEncode(bodyMap) : '';
      q['signature'] = KugouCrypto.signatureWebParams(q, body: bodyStr);
      final r = await _request(
        path: path,
        method: method,
        clearDefaultParams: true,
        notSign: true,
        params: q,
        rawBody: bodyStr.isNotEmpty ? bodyStr : null,
        extraHeaders: {
          if (bodyStr.isNotEmpty) 'Content-Type': 'application/json',
        },
        authOverride: acc,
      );
      return {'status': r.status, 'body': r.body};
    }

    switch (norm) {
      case '/youth/day/vip':
        return {'status': 200, 'body': await claimDayVip((params['receive_day'] ?? '').toString())};
      case '/youth/day/vip/upgrade':
        return {'status': 200, 'body': await upgradeDayVip()};
      case '/youth/vip':
        return {'status': 200, 'body': await claimConceptAd()};
      case '/youth/month/vip/record':
        final r = await _request(
          path: '/youth/v1/activity/get_month_vip_record',
          method: 'GET',
          params: {'latest_limit': _toInt(params['latest_limit']) ?? 100},
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/user/vip/detail':
      case '/youth/union/vip':
        final r = await _request(
          baseUrl: 'https://kugouvip.kugou.com',
          path: '/v1/get_union_vip',
          method: 'GET',
          params: {
            'busi_type': 'concept',
            'opt_product_types': 'dvip,qvip',
            'product_type': 'svip',
          },
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/user/batch/union/vipinfo':
      case '/v2/batch_union_vipinfo':
        final r = await _request(
          baseUrl: 'https://kugouvip.kugou.com',
          path: '/v2/batch_union_vipinfo',
          method: 'POST',
          jsonBody: params,
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/team/period/info':
        return teamReq('/youth/v1/ut/get_period_info', method: 'GET');
      case '/team/my/info':
        return teamReq(
          '/youth/v1/ut/get_my_team_info',
          method: 'GET',
          extraParams: {'period_id': params['period_id'] ?? ''},
        );
      case '/team/my/status':
        return teamReq(
          '/youth/v1/ut/get_user_status',
          method: 'GET',
          extraParams: {'period_id': params['period_id'] ?? ''},
        );
      case '/team/my':
        return teamReq(
          '/youth/v1/ut/create_team',
          method: 'POST',
          bodyMap: {'period_id': params['period_id'] ?? ''},
        );
      case '/team/join':
        return teamReq(
          '/youth/v1/ut/join_team',
          method: 'POST',
          bodyMap: {'team_code': params['team_code'] ?? ''},
        );
      case '/team/history':
        return teamReq(
          '/youth/v1/ut/get_team_record',
          method: 'GET',
          extraParams: {
            'page': params['page'] ?? 1,
            'page_size': params['page_size'] ?? 10,
          },
        );
      case '/youth/listen/song':
        final r = await _request(
          path: '/youth/v2/report/listen_song',
          method: 'POST',
          params: {'clientver': 10566},
          jsonBody: {'mixsongid': _toInt(params['mixsongid']) ?? 666075191},
          extraHeaders: {
            'User-Agent': 'Android13-1070-10566-201-0-ReportPlaySongToServerProtocol-wifi',
          },
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/user/grade/info':
        final r = await _request(
          path: '/user/v1/grade/get_grade_info',
          method: 'GET',
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/user/listen/report':
        final r = await _request(
          path: '/v1/user_listen_report',
          method: 'POST',
          jsonBody: params,
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/playhistory/upload':
        final r = await _request(
          path: '/playhistory/v1/upload',
          method: 'POST',
          jsonBody: params,
          authOverride: acc,
        );
        return {'status': r.status, 'body': r.body};
      case '/search':
        final kw = (params['keywords'] ?? params['keyword'] ?? '').toString();
        final songs = await searchSongs(kw, page: _toInt(params['page']) ?? 1, pageSize: _toInt(params['pagesize']) ?? 20);
        return {
          'status': 200,
          'body': {'status': 1, 'data': {'lists': songs.map((s) => s.toJson()).toList()}},
        };
      case '/song/url':
      case '/song/url/new':
        final h = (params['hash'] ?? '').toString();
        final q = AudioQuality.fromId(params['quality']?.toString());
        final st = await resolveSongStream(Song(id: h, hash: h, title: '', artist: ''), q);
        return {
          'status': 200,
          'body': {'status': st != null ? 1 : 0, 'url': st != null ? [st.url] : const []},
        };
      default:
        return {'status': 403, 'body': {'status': 0, 'msg': '未开放路由 $norm'}};
    }
  }

  Future<({bool ok, String message})> sendSongComment({
    required Song song,
    required String content,
    String specialId = '',
  }) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) return (ok: false, message: '请先登录酷狗账号');
    final text = content.trim();
    if (text.isEmpty) return (ok: false, message: '评论内容不能为空');
    var spId = specialId.trim();
    if (spId.isEmpty && (song.mixSongId ?? 0) > 0) {
      final probe = await getSongComments(song.mixSongId!, pageSize: 1);
      if (probe.comments.isNotEmpty) spId = probe.comments.first.specialId;
    }
    if (spId.isEmpty) return (ok: false, message: '未获取到歌曲评论池 ID');
    final dev = await ensureDeviceIdentity();
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final bodyJson = jsonEncode({
      'data': {
        'content': text,
        if ((song.mixSongId ?? 0) > 0) 'album_audio_id': song.mixSongId,
        'images': const [],
      },
    });
    try {
      final res = await _request(
        path: '/index.php',
        method: 'POST',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'r': 'commentsv3/add',
          'code': 'fc4be23b4e972707f36b8a828a93ba8a',
          'childrenid': spId,
          'childrenname': '${song.artist} - ${song.title}',
          'kugouid': acc.userid,
          'ver': 6,
          'clienttoken': acc.token,
          'appid': KugouCrypto.liteAppid,
          'clientver': KugouCrypto.liteClientver,
          'mid': dev.mid,
          'clienttime': nowSec,
          'key': KugouCrypto.signParamsKey('$nowSec${dev.mid}$bodyJson'),
          'uuid': '-',
          'dfid': dev.dfid.isNotEmpty ? dev.dfid : '-',
        },
        rawBody: bodyJson,
        extraHeaders: {
          'x-router': 'm.comment.service.kugou.com',
          'Content-Type': 'application/json; charset=UTF-8',
        },
      );
      final ok = _toInt(res.body['status']) == 1 || _toInt(res.body['err_code'] ?? res.body['error_code']) == 0;
      return (ok: ok, message: ok ? '评论发布成功' : (res.body['msg'] ?? res.body['error'] ?? '评论发布失败').toString());
    } catch (_) {
      return (ok: false, message: '评论发布异常');
    }
  }

  Future<({bool ok, bool isLiked, String message})> toggleCommentLike({
    required String specialId,
    required String commentId,
  }) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) {
      return (ok: false, isLiked: false, message: '请先登录酷狗账号');
    }
    if (specialId.isEmpty || commentId.isEmpty) {
      return (ok: false, isLiked: false, message: '评论参数不完整');
    }
    final dev = await ensureDeviceIdentity();
    final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    const moduleCode = 'fc4be23b4e972707f36b8a828a93ba8a';
    final assign = KugouCrypto.md5Hex('$moduleCode${ts}949ad1dac503e48ad6e86bb841383485');
    try {
      final res = await _request(
        baseUrl: 'https://mlike.kugou.com',
        path: '/like/handlelike',
        method: 'GET',
        clearDefaultParams: true,
        notSign: true,
        params: {
          'childrenid': specialId,
          'object': commentId,
          'assign': assign,
          'kugouid': acc.userid,
          'appid': KugouCrypto.liteAppid,
          'clienttoken': acc.token,
          'mid': dev.mid,
          'timestamp': ts,
          'modulecode': moduleCode,
          'format': 'json',
          'from': 'phone',
        },
        extraHeaders: {
          'Referer': 'https://www.kugou.com/',
          'Cookie': 'kg_mid=${dev.mid}; kg_dfid=${dev.dfid}',
        },
      );
      final ok = _toInt(res.body['status']) == 1 && (_toInt(res.body['err_code']) ?? 0) == 0;
      return (
        ok: ok,
        isLiked: _toInt(res.body['islike']) == 1,
        message: ok ? '' : (res.body['msg'] ?? '点赞失败').toString(),
      );
    } catch (_) {
      return (ok: false, isLiked: false, message: '点赞失败');
    }
  }

  // ==================== NORMALIZATION HELPERS ====================

  static final RegExp _imgUrlHint = RegExp(
    r'(imge\.kugou|singerimg|kgimg|kugouvideo|gimg|imgurl|\.jpg|\.jpeg|\.png|\.webp|\{size\})',
    caseSensitive: false,
  );

  /// 兜底用的"在整个返回体里找一个像图片地址的字符串"。
  ///
  /// 酷狗不同接口的封面字段名五花八门（`imgurl` / `sizable_cover` /
  /// `trans_param.union_cover.album_image_url` …），登录态和非登录态还不一样。
  /// 与其逐个猜字段名，不如：先在 key 里带 cover/img/pic/image/avatar 的字段里找，
  /// 再扫剩下的，取第一个看起来是图片 URL 的值。
  static String deepCoverUrl(dynamic node, {int depth = 0}) {
    if (node == null || depth > 5) return '';
    if (node is String) {
      final s = node.trim();
      if (s.isEmpty || s == 'null') return '';
      if (!s.startsWith('http') && !s.contains('{size}')) return '';
      if (!_imgUrlHint.hasMatch(s)) return '';
      return s;
    }
    if (node is List) {
      for (final v in node) {
        final r = deepCoverUrl(v, depth: depth + 1);
        if (r.isNotEmpty) return r;
      }
      return '';
    }
    if (node is Map) {
      final preferred = <String>[];
      final rest = <String>[];
      for (final k in node.keys) {
        final key = k.toString();
        final lk = key.toLowerCase();
        if (lk.contains('cover') ||
            lk.contains('img') ||
            lk.contains('pic') ||
            lk.contains('image') ||
            lk.contains('avatar')) {
          preferred.add(key);
        } else {
          rest.add(key);
        }
      }
      for (final k in [...preferred, ...rest]) {
        final r = deepCoverUrl(node[k], depth: depth + 1);
        if (r.isNotEmpty) return r;
      }
      return '';
    }
    return '';
  }

  /// 固定字段没取到就用 [deepCoverUrl] 兜底。
  static String _pickOrDeep(String primary, dynamic node) {
    final p = primary.trim();
    if (p.isNotEmpty && p != 'null') return p;
    return deepCoverUrl(node);
  }

  static String fixCoverUrl(String raw, [int size = 480]) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    var out = clean.replaceAll('{size}', '$size');
    if (out.startsWith('http://')) {
      out = 'https://${out.substring(7)}';
    } else if (out.startsWith('//')) {
      // 协议相对路径（酷狗部分接口会这么回），补上 https
      out = 'https:$out';
    } else if (out.startsWith('/') &&
        (out.contains('.jpg') || out.contains('.png') || out.contains('.webp'))) {
      out = 'https://imge.kugou.com$out';
    }
    return out;
  }

  static final RegExp _audioExtRe = RegExp(
    r'\.(mp3|flac|wav|m4a|aac|ogg|ape|wma|dsf|dff|opus)$',
    caseSensitive: false,
  );

  /// Strips trailing audio file extensions (`.mp3`, `.flac`, etc.) matching v2.9.1 `stripAudioExtension`.
  static String stripAudioExtension(String raw) =>
      raw.trim().replaceAll(_audioExtRe, '').trim();

  static String _stripHtml(String input) =>
      input.replaceAll(RegExp(r'<[^>]+>'), '').trim();

  /// Preserves 100% of plugin/local/radio track metadata without wiping non-KuGou keys!
  static Song fromPluginTrack(Map<String, dynamic> raw, {String? defaultPluginId}) {
    if ((raw['title'] ?? '').toString().trim().isEmpty &&
        (raw['songname'] != null || raw['SongName'] != null || raw['filename'] != null)) {
      return normalizeSong(raw);
    }
    final title = stripAudioExtension(_stripHtml((raw['title'] ?? raw['name'] ?? raw['songname'] ?? '未知歌曲').toString()));
    final artist = stripAudioExtension(_stripHtml((raw['artist'] ?? raw['singername'] ?? raw['author_name'] ?? '未知歌手').toString()));
    final hash = (raw['hash'] ?? raw['id'] ?? '').toString().trim();
    final localUri = (raw['localUri'] ?? raw['contentUri'] ?? raw['uri'] ?? '').toString().trim();
    final resolvedUrl = (raw['resolvedUrl'] ?? raw['url'] ?? raw['streamUrl'] ?? '').toString().trim();
    final durRaw = _toInt(raw['durationSec'] ?? raw['duration'] ?? raw['timelen']) ?? 0;
    final durSec = durRaw > 10000 ? (durRaw / 1000).round() : durRaw;
    Map<String, String>? headers;
    if (raw['headers'] is Map) {
      headers = (raw['headers'] as Map).map((k, v) => MapEntry('$k', '$v'));
    } else if (raw['streamHeaders'] is Map) {
      headers = (raw['streamHeaders'] as Map).map((k, v) => MapEntry('$k', '$v'));
    }
    return Song(
      id: (raw['id'] ?? (hash.isNotEmpty ? hash : '$artist-$title')).toString(),
      hash: hash.isNotEmpty ? hash : 'ext_${(raw['id'] ?? '$artist-$title').toString().hashCode}',
      title: title.isNotEmpty ? title : '未知歌曲',
      artist: artist.isNotEmpty ? artist : '未知歌手',
      album: _stripHtml((raw['album'] ?? '').toString()),
      durationSec: durSec,
      coverUrl: fixCoverUrl(_pickOrDeep((raw['coverUrl'] ?? raw['cover'] ?? raw['pic'] ?? '').toString(), raw), 480),
      hash320: raw['hash320']?.toString(),
      hashFlac: raw['hashFlac']?.toString(),
      hashHigh: raw['hashHigh']?.toString(),
      mixSongId: _toInt(raw['mixSongId'] ?? raw['mixsongid']),
      albumId: raw['albumId']?.toString(),
      authorId: raw['authorId']?.toString(),
      localUri: localUri.isNotEmpty && !localUri.startsWith('http') ? localUri : null,
      relativePath: raw['relativePath']?.toString(),
      folder: raw['folder']?.toString(),
      fileFormat: raw['format']?.toString() ?? raw['fileFormat']?.toString(),
      sourcePluginId: (raw['sourcePluginId'] ?? defaultPluginId ?? '').toString().trim().isEmpty
          ? null
          : (raw['sourcePluginId'] ?? defaultPluginId).toString().trim(),
      sourcePlatform: raw['sourcePlatform']?.toString(),
      resolvedUrl: resolvedUrl.startsWith('http') ? resolvedUrl : null,
      streamHeaders: headers,
      isLiveStream: raw['isLiveStream'] == true || raw['isLive'] == true,
      extra: raw['extra'] is Map ? Map<String, dynamic>.from(raw['extra'] as Map) : null,
    );
  }

  /// Recursive URL extractor with 1:1 parity with `trackUtils.ts` (`extractUrlsFromPayload`):
  /// traverses top-level keys, `data` (Map OR List), and nested `info` maps cleanly.
  static List<String> extractUrlsFromBody(Map<String, dynamic> body) =>
      _extractUrls(body);

  static List<String> _extractUrls(Map<String, dynamic> body) {
    final out = <String>[];
    final seen = <String>{};
    void collect(dynamic val, [int depth = 0]) {
      if (val == null || depth > 5) return;
      if (val is String) {
        final s = val.trim();
        if ((s.startsWith('http://') || s.startsWith('https://')) &&
            seen.add(s)) {
          out.add(s);
        }
      } else if (val is List) {
        for (final item in val) {
          collect(item, depth + 1);
        }
      } else if (val is Map) {
        collect(val['url'], depth + 1);
        collect(val['play_url'], depth + 1);
        collect(val['playUrl'], depth + 1);
        collect(val['backupUrl'], depth + 1);
        collect(val['backup_url'], depth + 1);
        collect(val['backupUrls'], depth + 1);
        collect(val['info'], depth + 1);
        collect(val['data'], depth + 1);
      }
    }

    collect(body);
    return out;
  }

  /// 调试用：直接拿接口原始 body，排查封面字段用。
  Future<Map<String, dynamic>> debugRawBody({
    required String path,
    Object? jsonBody,
    Map<String, dynamic>? params,
    Map<String, String>? extraHeaders,
    String method = 'POST',
  }) async {
    final res = await _request(
      path: path,
      method: method,
      jsonBody: jsonBody,
      params: params,
      extraHeaders: extraHeaders,
    );
    return res.body;
  }

  /// 封面链路取证：把首页三条列表接口的原始 payload 摘要 + 搜索兜底结果
  /// 一起返回，交给上层落成 JSON 文件（不依赖 hilog，掉线也不丢证据）。
  Future<Map<String, dynamic>> probeCoverChain() async {
    final out = <String, dynamic>{};

    Future<void> dump(String key, Map<String, dynamic> body) async {
      final data = body['data'];
      List<dynamic>? list;
      if (data is Map) {
        for (final k in ['song_list', 'list', 'lists', 'info']) {
          final v = data[k];
          if (v is List) {
            list = v;
            break;
          }
        }
        if (list == null) {
          for (final v in data.values) {
            if (v is List && v.isNotEmpty && v.first is Map) {
              list = v;
              break;
            }
          }
        }
      }
      final items = <String>[];
      var withCover = 0;
      final sampleKeys = <String>{};
      for (final raw in (list ?? const []).take(6)) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        sampleKeys.addAll(m.keys.map((e) => e.toString()));
        final song = normalizeSong(m);
        if (song.coverUrl.isNotEmpty) withCover++;
        items.add('${song.title} / ${song.artist} -> "${song.coverUrl}"');
      }
      String sample = '';
      if (list != null && list.isNotEmpty && list.first is Map) {
        try {
          sample = jsonEncode(list.first);
        } catch (_) {}
        if (sample.length > 2400) sample = sample.substring(0, 2400);
      }
      out[key] = {
        'bodyKeys': body.keys.toList(),
        'status': body['status'] ?? body['error_code'] ?? body['errcode'],
        'listLen': list?.length ?? -1,
        'withCover': withCover,
        'items': items,
        'topKeys': sampleKeys.toList(),
        'sample': sample,
      };
    }

    try {
      await dump(
        'everyday',
        await debugRawBody(
          path: '/everyday_song_recommend',
          method: 'POST',
          params: {'platform': 'android'},
          extraHeaders: {'x-router': 'everydayrec.service.kugou.com'},
        ),
      );
    } catch (e) {
      out['everyday'] = {'error': '$e'};
    }

    try {
      await dump(
        'newSongs',
        await debugRawBody(
          path: '/v1/rank/vol',
          method: 'GET',
          params: {'area_code': 1, 'rank_ids': 21608, 'page': 1, 'pagesize': 10},
          extraHeaders: {'x-router': 'mobiles.kugou.com'},
        ),
      );
    } catch (e) {
      out['newSongs'] = {'error': '$e'};
    }

    try {
      final hits = await searchSongs('大鱼 周深', pageSize: 5);
      out['search'] = {
        'hits': hits.length,
        'first': hits.isEmpty
            ? ''
            : '${hits.first.title} / ${hits.first.artist} -> "${hits.first.coverUrl}"',
      };
    } catch (e) {
      out['search'] = {'error': '$e'};
    }

    try {
      out['dev'] = await ensureDeviceIdentity().then(
        (d) => {'mid': d.mid, 'dfid': d.dfid},
      );
    } catch (_) {}

    return out;
  }

  static int _coverDebugBudget = 6;

  static Song normalizeSong(Map<String, dynamic> raw) {
    final audioInfo = raw['audio_info'] is Map ? raw['audio_info'] as Map : const {};
    final base = raw['base'] is Map ? raw['base'] as Map : const {};
    final albumInfo = raw['album_info'] is Map ? raw['album_info'] as Map : const {};
    final albumInfoCompact = raw['albuminfo'] is Map ? raw['albuminfo'] as Map : const {};
    final albumMap = raw['album'] is Map ? raw['album'] as Map : const {};
    final transParam = raw['trans_param'] is Map ? raw['trans_param'] as Map : const {};

    String pickStr(List<dynamic> vals) {
      for (final v in vals) {
        final s = v?.toString().trim() ?? '';
        if (s.isNotEmpty && s != 'null') return s;
      }
      return '';
    }

    final hqObj = raw['HQ'] is Map ? raw['HQ'] as Map : const {};
    final sqObj = raw['SQ'] is Map ? raw['SQ'] as Map : const {};
    final hrObj = raw['HiRes'] is Map ? raw['HiRes'] as Map : const {};

    final hash128 = pickStr([
      raw['hash'],
      raw['FileHash'],
      raw['filehash'],
      audioInfo['hash'],
      audioInfo['hash_128'],
    ]);
    var hash320 = pickStr([
      raw['hash_320'],
      raw['HQFileHash'],
      raw['320hash'],
      hqObj['Hash'],
      hqObj['hash'],
      audioInfo['hash_320'],
    ]);
    var hashFlac = pickStr([
      raw['hash_flac'],
      raw['hashflac'],
      raw['SQFileHash'],
      raw['sqhash'],
      sqObj['Hash'],
      sqObj['hash'],
      audioInfo['hash_flac'],
    ]);
    var hashHigh = pickStr([
      raw['hash_high'],
      raw['high_hash'],
      raw['HiResFileHash'],
      hrObj['Hash'],
      hrObj['hash'],
      audioInfo['hash_high'],
    ]);

    if (raw['relate_goods'] is List) {
      for (final g in (raw['relate_goods'] as List).whereType<Map>()) {
        final gh = (g['hash'] ?? '').toString().trim();
        if (gh.length < 16) continue;
        final lvl = _toInt(g['level']) ?? 0;
        final q = (g['quality'] ?? '').toString().trim().toLowerCase();
        if (hashHigh.isEmpty && (lvl == 6 || q == 'high')) {
          hashHigh = gh;
        } else if (hashFlac.isEmpty && (lvl == 5 || q == 'flac')) {
          hashFlac = gh;
        } else if (hash320.isEmpty && (lvl == 4 || q == '320')) {
          hash320 = gh;
        }
      }
    }

    final hash = hash128.isNotEmpty
        ? hash128
        : hash320.isNotEmpty
            ? hash320
            : hashFlac.isNotEmpty
                ? hashFlac
                : hashHigh;

    var rawName = stripAudioExtension(
      _stripHtml(
        pickStr([
          raw['songname'],
          raw['SongName'],
          raw['song_name'],
          base['songname'],
          base['song_name'],
          raw['ori_audio_name'],
          raw['audio_name'],
          base['audio_name'],
          raw['name'],
          raw['filename'],
        ]),
      ),
    );
    var rawArtist = stripAudioExtension(
      _stripHtml(
        pickStr([
          raw['author_name'],
          base['author_name'],
          raw['singername'],
          raw['SingerName'],
        ]),
      ),
    );

    final artistRefs = <SongArtistRef>[];
    final seenArtist = <String>{};
    void collectArtists(dynamic listRaw) {
      if (listRaw is! List) return;
      for (final a in listRaw.whereType<Map>()) {
        final name = stripAudioExtension(_stripHtml((a['author_name'] ?? a['name'] ?? a['singername'] ?? '').toString()));
        final aid = (a['author_id'] ?? a['id'] ?? a['singerid'] ?? '').toString().trim();
        final cleanId = aid == '0' ? '' : aid;
        if (name.isEmpty || !seenArtist.add(name.toLowerCase())) continue;
        artistRefs.add(SongArtistRef(id: cleanId, name: name));
      }
    }

    collectArtists(raw['authors']);
    collectArtists(raw['Singers']);
    collectArtists(raw['singerinfo']);
    collectArtists(base['authors']);

    if (rawArtist.isEmpty && artistRefs.isNotEmpty) {
      rawArtist = artistRefs.map((a) => a.name).join(' / ');
    }
    String normArtistTokens(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[、，,&/／\s]+'), ' ')
        .trim();

    final sepMatch = RegExp(r'\s+[-–—]\s+').firstMatch(rawName);
    if (sepMatch != null && sepMatch.start > 0) {
      final left = stripAudioExtension(rawName.substring(0, sepMatch.start));
      final right = stripAudioExtension(rawName.substring(sepMatch.end));
      if (left.isNotEmpty && right.isNotEmpty) {
        if (rawArtist.isEmpty || rawArtist == '未知歌手') {
          rawArtist = left;
          rawName = right;
        } else {
          final normLeft = normArtistTokens(left);
          final normArtist = normArtistTokens(rawArtist);
          if (normLeft == normArtist ||
              normArtist.contains(normLeft) ||
              normLeft.contains(normArtist)) {
            rawName = right;
          }
        }
      }
    }

    final durVal = _toInt(
          raw['timelen'] ??
              raw['time_len'] ??
              raw['time_length'] ??
              raw['timelength'] ??
              raw['Duration'] ??
              raw['duration'] ??
              audioInfo['timelen'] ??
              audioInfo['duration'],
        ) ??
        0;
    final durationSec = durVal > 10000 ? (durVal / 1000).round() : durVal;

    // 封面字段在不同接口里叫法不一样，偶尔还是「列表」（union_cover 就是典型），
    // 所以这里既要吃 Map/List，也要按 http 前缀过滤掉脏值。
    String pickCover(List<dynamic> vals) {
      for (final v in vals) {
        if (v is List) {
          final inner = pickCover(v);
          if (inner.isNotEmpty) return inner;
        } else if (v is Map) {
          final inner = pickCover([
            v['sizable_cover'],
            v['cover'],
            v['img'],
            v['imgurl'],
            v['url'],
            v['union_cover'],
          ]);
          if (inner.isNotEmpty) return inner;
        } else {
          final s = v?.toString().trim() ?? '';
          if (s.isEmpty || s == 'null') continue;
          if (s.startsWith('http') || s.startsWith('//') || s.contains('{size}')) {
            return s;
          }
          // 少数接口只给相对路径 /img/xxx.jpg
          if (s.startsWith('/') &&
              (s.contains('.jpg') ||
                  s.contains('.png') ||
                  s.contains('.webp') ||
                  s.contains('.jpeg'))) {
            return s;
          }
        }
      }
      return '';
    }

    final coverPicked = pickCover(<dynamic>[
      raw['sizable_cover'],
      transParam['union_cover'],
      raw['album_sizable_cover'],
      albumInfo['sizable_cover'],
      albumInfo['cover'],
      albumInfoCompact['sizable_cover'],
      albumInfoCompact['cover'],
      albumMap['sizable_cover'],
      albumMap['cover'],
      raw['audio_sizable_cover'],
      raw['single_sizable_cover'],
      raw['banner_sizable_cover'],
      raw['album_img_9'],
      raw['imgurl'],
      raw['album_img'],
      raw['albumimage'],
      raw['cover'],
      raw['img'],
      raw['Image'],
      raw['pic'],
      transParam,
    ]);
    // 上面这套固定字段在登录态/部分接口里经常整块缺失（每日推荐、云端歌单就是），
    // 取不到就把整个 item（含 trans_param、album_info 等嵌套）扫一遍兜底。
    final coverRaw = coverPicked.isNotEmpty ? coverPicked : deepCoverUrl(raw);

    if (coverRaw.isEmpty && _coverDebugBudget > 0) {
      _coverDebugBudget--;
      try {
        final dump = jsonEncode(raw);
        meluneImageLog(
          '[MELUNE v3] cover-less payload: ${dump.length > 1500 ? dump.substring(0, 1500) : dump}',
        );
      } catch (_) {}
    }

    final mixId = _toInt(
      raw['mixsongid'] ??
          raw['mixSongId'] ??
          raw['album_audio_id'] ??
          raw['MixSongID'] ??
          base['album_audio_id'],
    );    final fileId = _toInt(raw['fileid'] ?? raw['fileId']);
    final addedAt = _toInt(raw['addtime'] ?? raw['add_time'] ?? raw['create_time']);
    final albumIdRaw = pickStr([
      raw['album_id'],
      raw['AlbumID'],
      raw['albumid'],
      albumInfo['album_id'],
      albumInfo['id'],
      albumInfoCompact['album_id'],
      albumInfoCompact['id'],
      albumMap['album_id'],
      albumMap['id'],
      base['album_id'],
    ]);
    String? authorId;
    final firstWithId = artistRefs.where((a) => a.id.isNotEmpty).firstOrNull;
    if (firstWithId != null) {
      authorId = firstWithId.id;
    } else {
      final rawAid = pickStr([
        raw['author_id'],
        raw['SingerId'],
        raw['singerid'],
        base['author_id'],
        audioInfo['author_id'],
      ]);
      if (rawAid.isNotEmpty && rawAid != '0') authorId = rawAid;
    }

    final privInt = _toInt(raw['privilege'] ?? raw['Privilege'] ?? raw['pay_type']) ?? 0;

    return Song(
      id: (mixId != null && mixId.toInt() > 0) ? '${mixId.toInt()}' : (hash.isNotEmpty ? hash : '$rawArtist-$rawName'),
      hash: hash,
      hash320: hash320.isNotEmpty ? hash320 : null,
      hashFlac: hashFlac.isNotEmpty ? hashFlac : null,
      hashHigh: hashHigh.isNotEmpty ? hashHigh : null,
      mixSongId: mixId?.toInt(),
      fileId: fileId?.toInt(),
      addedAt: addedAt,
      albumId: albumIdRaw.isNotEmpty && albumIdRaw != '0' ? albumIdRaw : null,
      authorId: authorId,
      title: rawName.isNotEmpty ? rawName : '未知歌曲',
      artist: rawArtist.isNotEmpty ? rawArtist : '未知歌手',
      artists: artistRefs,
      album: _stripHtml(
        pickStr([
          raw['album_name'],
          raw['AlbumName'],
          raw['albumname'],
          albumInfo['album_name'],
          albumInfo['name'],
          albumInfoCompact['album_name'],
          albumInfoCompact['name'],
          albumMap['album_name'],
          albumMap['name'],
          if (raw['album'] is String) raw['album'],
          base['album_name'],
          base['albumname'],
          raw['remark'],
        ]),
      ),
      durationSec: durationSec,
      coverUrl: fixCoverUrl(coverRaw, 480),
      isVip: privInt == 10 || privInt == 8,
      isGray: privInt == 5,
    );
  }

  /// Fetches KuGou similar/related songs for a given `mixSongId` (`/v2/similar_song` with
  /// graceful fallback to `/v1/audio_related` & `getPersonalFm`).
  Future<List<Song>> getRelatedSongs(int mixSongId, {int pageSize = 20}) async {
    if (mixSongId <= 0) return const [];
    try {
      final res = await _request(
        path: '/v2/similar_song',
        method: 'POST',
        jsonBody: {
          'mixsongid': mixSongId,
          'page': 1,
          'pagesize': pageSize,
        },
        extraHeaders: {'x-router': 'musicapi.kugou.com'},
      );
      final raw = res.body['data'];
      final list = raw is List
          ? raw
          : (raw is Map && raw['list'] is List
              ? raw['list'] as List
              : (raw is Map && raw['songs'] is List ? raw['songs'] as List : const []));
      final parsed = list
          .whereType<Map>()
          .map((m) => normalizeSong(Map<String, dynamic>.from(m)))
          .where((s) => s.hash.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty) return parsed;
    } catch (_) {}
    try {
      final fm = await getPersonalFm(mode: 'normal', songPoolId: mixSongId % 3);
      return fm.take(pageSize).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Fetches a genuinely fresh deduplicated Daily Recommend batch (`换一批`, Fixes #137),
  /// combining seed-track related recommendations + rotating Personal FM song pools while
  /// excluding previously seen & disliked tracks (1:1 parity with MELUNE v2.9.1 `getFreshDailyBatch`).
  Future<List<Song>> getFreshDailyBatch({
    List<Song> seedSongs = const [],
    Set<String> excludeKeys = const {},
    int batchIndex = 0,
    int limit = 30,
  }) async {
    final seen = <String>{...excludeKeys};
    final out = <Song>[];

    void addCandidate(Song s) {
      final k = s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id;
      if (k.isEmpty || !seen.add(k)) return;
      out.add(s);
    }

    // 1. Pull two different Personal FM pools rotated by batchIndex
    final poolOrder = [batchIndex % 3, (batchIndex + 1) % 3, (batchIndex + 2) % 3];
    final modeOrder = ['normal', 'small', 'peak'];
    final fmMode = modeOrder[batchIndex % modeOrder.length];
    final fmBatches = await Future.wait([
      getPersonalFm(mode: fmMode, songPoolId: poolOrder[0]),
      getPersonalFm(mode: modeOrder[(batchIndex + 1) % modeOrder.length], songPoolId: poolOrder[1]),
    ]);
    for (final list in fmBatches) {
      for (final s in list) {
        addCandidate(s);
      }
    }

    // 2. Pull related songs from up to 3 varied seed tracks with mixSongId
    final seedsWithId = seedSongs.where((s) => (s.mixSongId ?? 0) > 0).toList();
    if (seedsWithId.isNotEmpty && out.length < limit) {
      final start = (batchIndex * 3) % seedsWithId.length;
      final picked = <Song>[];
      for (var i = 0; i < 3 && i < seedsWithId.length; i++) {
        picked.add(seedsWithId[(start + i) % seedsWithId.length]);
      }
      final relLists = await Future.wait(
        picked.map((s) => getRelatedSongs(s.mixSongId!, pageSize: 15)),
      );
      for (final list in relLists) {
        for (final s in list) {
          addCandidate(s);
        }
      }
    }

    // 3. Fallback top-up from everyday recommend if still short
    if (out.length < 12) {
      final base = await getEverydayRecommend();
      for (final s in base) {
        addCandidate(s);
      }
    }

    out.shuffle();
    return out.take(limit).toList();
  }

  /// KuGou Audio Recognition (`POST /fingerprint.service/v1/music_trackid_mulit`) from 8kHz mono 16-bit PCM.
  /// Strictly matches MELUNE v2.9.1 `audio_match.js` + `request.js` + `helper.js`:
  /// includes raw PCM bytes inside `signatureAndroidParams` MD5 and standard Android gateway headers!
  Future<List<AudioMatchResult>> matchAudioPcm(Uint8List pcmBytes) async {
    if (pcmBytes.length < 1024) return const [];
    final dev = await ensureDeviceIdentity();
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final uid = _activeAccount?.userid ?? '';
    final tok = _activeAccount?.token ?? '';
    final params = <String, dynamic>{
      'fpid': DateTime.now().millisecondsSinceEpoch,
      'area_code': 1,
      'include_unpublish': 1,
      'useid': uid.isNotEmpty ? uid : 0,
      'multi_result': 1,
      'appid': KugouCrypto.liteAppid,
      'clientver': KugouCrypto.liteClientver,
      'clienttime': nowSec,
      'dfid': dev.dfid.isNotEmpty ? dev.dfid : '-',
      'mid': dev.mid,
      'uuid': '-',
      if (tok.isNotEmpty) 'token': tok,
      if (uid.isNotEmpty && uid != '0') 'userid': uid,
    };
    params['signature'] = KugouCrypto.signatureAndroidParams(
      params,
      bodyBytes: pcmBytes,
      isLite: true,
    );
    final uri = Uri.https(
      'gateway.kugou.com',
      '/fingerprint.service/v1/music_trackid_mulit',
      params.map((k, v) => MapEntry(k, '$v')),
    );
    try {
      final req = await _http.postUrl(uri);
      req.headers.set('Content-Type', 'application/octet-stream');
      req.headers.set('User-Agent', 'KuGou/11490 (Android)');
      req.headers.set('dfid', dev.dfid.isNotEmpty ? dev.dfid : '-');
      req.headers.set('mid', dev.mid);
      req.headers.set('clienttime', '$nowSec');
      req.headers.set('kg-rc', '1');
      req.headers.set('kg-thash', '5d816a0');
      req.headers.set('kg-rec', '1');
      req.headers.set('kg-rf', 'B9EDA08A64250DEFFBCADDEE00F8F25F');
      req.contentLength = pcmBytes.length;
      req.add(pcmBytes);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final text = await utf8.decodeStream(resp);
      final decoded = jsonDecode(text);
      final rawList = (decoded is Map && decoded['data'] is List) ? decoded['data'] as List : const [];
      final out = <AudioMatchResult>[];
      for (final raw in rawList.whereType<Map>()) {
        final m = Map<String, dynamic>.from(raw);
        final hash = (m['hash'] ?? m['hash_128'] ?? m['hash_320'] ?? '').toString().trim();
        final baseTitle = (m['songname'] ?? '').toString().trim();
        if (hash.isEmpty || baseTitle.isEmpty) continue;
        final suffix = (m['songNameSuffix'] ?? '').toString().trim();
        final albumArr = m['album'] is List ? m['album'] as List : const [];
        final firstAlb = albumArr.isNotEmpty && albumArr.first is Map
            ? Map<String, dynamic>.from(albumArr.first as Map)
            : const <String, dynamic>{};
        final durMs = _toInt(m['timelength_128']) ?? 0;
        final dist = (m['dist'] as num?)?.toDouble() ?? 0.0;
        final pct = dist <= 0 ? 96 : (100 - dist * 4).round().clamp(60, 99);
        out.add(
          AudioMatchResult(
            scorePct: pct,
            song: Song(
              id: (_toInt(m['mixsongid']) ?? 0) > 0 ? '${_toInt(m['mixsongid'])}' : hash,
              hash: hash,
              hash320: (m['hash_320'] ?? '').toString().trim().isNotEmpty
                  ? m['hash_320'].toString().trim()
                  : null,
              mixSongId: _toInt(m['mixsongid']),
              albumId: (firstAlb['album_id'] ?? '').toString(),
              title: suffix.isNotEmpty ? '$baseTitle$suffix' : baseTitle,
              artist: (m['singername'] ?? '').toString().trim().isNotEmpty
                  ? m['singername'].toString().trim()
                  : '未知歌手',
              album: (firstAlb['albumname'] ?? '').toString().trim(),
              durationSec: (durMs / 1000).round(),
              coverUrl: fixCoverUrl(_pickOrDeep((m['union_cover'] ?? '').toString(), m), 480),
            ),
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Full 5-step KuGou Cloud Disk Upload (Catalog MD5 match -> BSS Auth -> Multipart/Instant -> /v1/add_files).
  Future<({bool ok, bool instantUpload, String message})> uploadCloudTrackStepByStep({
    required String fileMd5,
    required int fileSizeBytes,
    required String ext,
    required String fileName,
    String title = '',
    String artist = '',
    int durationMs = 0,
    int bitrateKbps = 320,
    required Future<({String base64, int bytesRead})> Function(int offset, int length) readSlice,
    void Function(CloudUploadProgress progress)? onProgress,
  }) async {
    final acc = _activeAccount;
    if (acc == null || !acc.isLoggedIn) {
      return (ok: false, instantUpload: false, message: '请先登录酷狗账号后再上传云盘');
    }
    final dev = await ensureDeviceIdentity();
    final filename = fileMd5.trim().toLowerCase();
    final extendname = ext.replaceFirst('.', '').trim().toLowerCase();
    const bucket = 'musicclound';
    const reqAppid = KugouCrypto.liteAppid;
    const reqClientver = KugouCrypto.liteClientver;

    if (filename.length != 32) {
      return (ok: false, instantUpload: false, message: '文件 MD5 计算异常');
    }
    if (fileSizeBytes <= 0 || fileSizeBytes > 100 * 1024 * 1024) {
      return (ok: false, instantUpload: false, message: '仅支持 100MB 以内的音频文件');
    }

    String signBss(Map<String, dynamic> map) {
      final copy = Map<String, dynamic>.from(map);
      copy['signature'] = KugouCrypto.signatureAndroidParams(copy, isLite: true);
      return Uri(queryParameters: copy.map((k, v) => MapEntry(k, '$v'))).query;
    }

    Future<({int status, String body})> bssReq(
      String url, {
      required String method,
      Map<String, String>? headers,
      Uint8List? bodyBytes,
    }) async {
      final req = await _http.openUrl(method, Uri.parse(url));
      req.headers.set('User-Agent', 'Android15-1070-$reqClientver-201-0-wifi');
      req.headers.set('KG-RC', '1');
      req.headers.set('KG-Rec', '1');
      req.headers.set('KG-THash', '13a3164');
      headers?.forEach((k, v) => req.headers.set(k, v));
      if (bodyBytes != null) {
        req.contentLength = bodyBytes.length;
        req.add(bodyBytes);
      }
      final resp = await req.close().timeout(const Duration(seconds: 40));
      final text = await utf8.decodeStream(resp);
      return (status: resp.statusCode, body: text);
    }

    Map<String, dynamic> parseJson(String raw) {
      try {
        final d = jsonDecode(raw);
        return d is Map ? Map<String, dynamic>.from(d) : const {};
      } catch (_) {
        return const {};
      }
    }

    try {
      // Step 0: Catalog Match by MD5
      onProgress?.call(CloudUploadProgress(stage: 'matching', percent: 5, uploadedBytes: 0, totalBytes: fileSizeBytes));
      var hashStd = filename;
      var audioId = 0;
      var albumAudioId = 0;
      var authorName = artist.trim();
      var trackName = title.trim().isNotEmpty
          ? title.trim()
          : fileName.replaceFirst(RegExp(r'\.[^.]+$'), '').trim();
      try {
        final ct = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final mRes = await _request(
          path: '/v2/album_audio/audio',
          baseUrl: 'http://kmr.service.kugou.com',
          method: 'POST',
          clearDefaultParams: true,
          notSign: true,
          extraHeaders: const {'x-router': 'kmr.service.kugou.com', 'Content-Type': 'application/json'},
          jsonBody: {
            'appid': reqAppid,
            'clienttime': ct,
            'clientver': reqClientver,
            'data': [
              {'hash': filename},
            ],
            'dfid': dev.dfid,
            'key': KugouCrypto.signParamsKey('$ct', appid: reqAppid, clientver: reqClientver),
            'mid': dev.mid,
            'show_privilege': 0,
            'show_author_alias': 0,
            'show_rel_album_audio_info': 0,
            'show_remarks': 0,
          },
        );
        final dList = mRes.body['data'];
        if (dList is List && dList.isNotEmpty) {
          final first = dList.first is List && (dList.first as List).isNotEmpty
              ? (dList.first as List).first
              : dList.first;
          if (first is Map) {
            final ai = first['audio_info'] is Map ? first['audio_info'] as Map : const {};
            albumAudioId = _toInt(first['album_audio_id']) ?? 0;
            audioId = _toInt(ai['audio_id'] ?? first['audio_id']) ?? 0;
            final hs = (ai['hash'] ?? first['hash'] ?? '').toString().trim();
            if (hs.isNotEmpty) hashStd = hs.toLowerCase();
            if (authorName.isEmpty) authorName = (first['author_name'] ?? '').toString().trim();
            if (trackName.isEmpty) {
              trackName = (first['ori_audio_name'] ?? first['audio_name'] ?? '').toString().trim();
            }
          }
        }
      } catch (_) {}

      final displayFileName = '${authorName.isNotEmpty ? '$authorName - ' : ''}$trackName.$extendname';

      // Step 1: Acquire BSS Upload Auth
      onProgress?.call(CloudUploadProgress(stage: 'auth', percent: 10, uploadedBytes: 0, totalBytes: fileSizeBytes));
      final buVerifyCode = KugouCrypto.md5Hex('$reqAppid${bucket}8ae10344e9738dcb');
      final authQs = signBss({
        'bucket': bucket,
        'filename': filename,
        'method': 'POST',
        'loginType': 1,
        'buVerifyCode': buVerifyCode,
        'extranet': 1,
        'userid': acc.userid,
        'token': acc.token,
        'version': reqClientver,
        'dfid': dev.dfid,
        'mid': dev.mid,
        'uuid': dev.guid,
        'appid': reqAppid,
        'clientver': reqClientver,
        'clienttime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      final authRes = await bssReq(
        'https://gateway.kugou.com/bsstrackercdngz/v1/upload/auth?$authQs',
        method: 'GET',
      );
      final authJson = parseJson(authRes.body);
      final authorization = ((authJson['data'] is Map) ? authJson['data']['authorization'] : '')
          .toString()
          .trim();
      if (authorization.isEmpty) {
        return (
          ok: false,
          instantUpload: false,
          message: (authJson['msg'] ?? authJson['error'] ?? '获取酷狗云盘上传授权失败').toString(),
        );
      }

      // Step 2: Initiate Multipart / Instant Upload Check
      onProgress?.call(CloudUploadProgress(stage: 'initiating', percent: 14, uploadedBytes: 0, totalBytes: fileSizeBytes));
      final initQs = signBss({
        'bucket': bucket,
        'filename': filename,
        'ssl': 1,
        'extendname': extendname,
        'version': reqClientver,
        'userid': acc.userid,
        'token': acc.token,
        'authorization': authorization,
        'dfid': dev.dfid,
        'mid': dev.mid,
        'uuid': dev.guid,
        'appid': reqAppid,
        'clientver': reqClientver,
        'clienttime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      final initRes = await bssReq(
        'https://bssulbig.kugou.com/v2/multipart/initiate/music?$initQs',
        method: 'POST',
        headers: {'Authorization': authorization},
      );
      final initJson = parseJson(initRes.body);
      final initData = initJson['data'] is Map ? Map<String, dynamic>.from(initJson['data'] as Map) : const <String, dynamic>{};
      var externalHost = (initData['external_host'] ?? '').toString().trim().replaceAll(RegExp(r'/+$'), '');
      if (externalHost.isNotEmpty && !externalHost.startsWith('http')) {
        externalHost = 'https://$externalHost';
      }
      final uploadId = (initData['upload_id'] ?? '').toString().trim();
      var bssFileHash = (initData['x-bss-filename'] ?? filename).toString().trim();
      final instantUpload = uploadId.isEmpty;

      // Step 3 & 4: Upload 1MB chunks + Complete
      if (!instantUpload) {
        if (externalHost.isEmpty) {
          return (ok: false, instantUpload: false, message: '云盘节点初始化失败');
        }
        const partSize = 1024 * 1024;
        final totalParts = math.max(1, (fileSizeBytes / partSize).ceil());
        var uploaded = 0;
        for (var i = 0; i < totalParts; i++) {
          final offset = i * partSize;
          final want = math.min(partSize, fileSizeBytes - offset);
          final slice = await readSlice(offset, want);
          if (slice.base64.isEmpty || slice.bytesRead <= 0) {
            return (ok: false, instantUpload: false, message: '读取第 ${i + 1} 分片失败');
          }
          final bytes = base64Decode(slice.base64);
          final upQs = signBss({
            'bucket': bucket,
            'authorization': authorization,
            'filename': filename,
            'partnumber': i + 1,
            'upload_id': uploadId,
            'body_empty': 1,
            'version': reqClientver,
            'userid': acc.userid,
            'token': acc.token,
            'dfid': dev.dfid,
            'mid': dev.mid,
            'uuid': dev.guid,
            'appid': reqAppid,
            'clientver': reqClientver,
            'clienttime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          });
          final partRes = await bssReq(
            '$externalHost/v3/multipart/upload?$upQs',
            method: 'POST',
            headers: {
              'Authorization': authorization,
              'Content-Type': 'application/octet-stream',
            },
            bodyBytes: bytes,
          );
          final pJson = parseJson(partRes.body);
          if (_toInt(pJson['status']) != 1 && (partRes.status < 200 || partRes.status >= 300 || _toInt(pJson['status']) == 0)) {
            return (ok: false, instantUpload: false, message: '分片 ${i + 1}/$totalParts 上传失败');
          }
          uploaded = math.min(fileSizeBytes, uploaded + slice.bytesRead);
          final pct = (14 + (uploaded / fileSizeBytes * 74)).round().clamp(14, 88);
          onProgress?.call(CloudUploadProgress(stage: 'uploading', percent: pct, uploadedBytes: uploaded, totalBytes: fileSizeBytes));
        }

        onProgress?.call(CloudUploadProgress(stage: 'completing', percent: 91, uploadedBytes: fileSizeBytes, totalBytes: fileSizeBytes));
        final compQs = signBss({
          'bucket': bucket,
          'authorization': authorization,
          'filename': filename,
          'partnumber': totalParts,
          'upload_id': uploadId,
          'md5': filename,
          'version': reqClientver,
          'userid': acc.userid,
          'token': acc.token,
          'if_id3': 1,
          'dfid': dev.dfid,
          'mid': dev.mid,
          'uuid': dev.guid,
          'appid': reqAppid,
          'clientver': reqClientver,
          'clienttime': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        });
        final compRes = await bssReq(
          '$externalHost/v3/multipart/complete?$compQs',
          method: 'POST',
          headers: {'Authorization': authorization},
        );
        final compJson = parseJson(compRes.body);
        if (_toInt(compJson['status']) != 1) {
          return (ok: false, instantUpload: false, message: '云盘文件校验合并失败');
        }
        final nextHash = ((compJson['data'] is Map) ? compJson['data']['x-bss-filename'] : '')
            .toString()
            .trim();
        if (nextHash.isNotEmpty) bssFileHash = nextHash;
      } else {
        onProgress?.call(CloudUploadProgress(stage: 'instant', percent: 90, uploadedBytes: fileSizeBytes, totalBytes: fileSizeBytes));
      }

      // Step 5: Register track to Cloud Disk (/v1/add_files)
      onProgress?.call(CloudUploadProgress(stage: 'committing', percent: 96, uploadedBytes: fileSizeBytes, totalBytes: fileSizeBytes));
      final bitrateCode = (extendname == 'flac' || extendname == 'wav' || extendname == 'ape' || bitrateKbps >= 700)
          ? 5
          : (bitrateKbps >= 256 ? 4 : 2);
      final clienttime = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final aes = KugouCrypto.playlistAesEncrypt({
        'data': [
          {
            'name': displayFileName,
            'ext': extendname,
            'author_name': authorName,
            'hash': bssFileHash,
            'hash_std': hashStd,
            'audio_id': audioId,
            'bitrate': bitrateCode,
            'album_audio_id': albumAudioId,
            'size': fileSizeBytes,
            'timelen': math.max(0, durationMs),
          },
        ],
        'list_ver': 0,
      });
      final pHex = KugouCrypto.rsaEncryptPkcs1Hex(
        {'aes': aes.key, 'uid': acc.userid, 'token': acc.token},
        isLite: true,
      ).toUpperCase();
      final addUri = Uri.https('mcloudservice.kugou.com', '/v1/add_files', {
        'clienttime': '$clienttime',
        'mid': dev.mid,
        'key': KugouCrypto.signParamsKey('$clienttime', appid: reqAppid, clientver: reqClientver),
        'clientver': '$reqClientver',
        'appid': '$reqAppid',
        'p': pHex,
      });
      final addReq = await _http.postUrl(addUri);
      addReq.headers.set('Content-Type', 'application/octet-stream');
      addReq.headers.set('User-Agent', 'Android15-1070-$reqClientver-201-0-wifi');
      addReq.headers.set('Cookie', 'KUGOU_API_MID=${dev.mid}; dfid=${dev.dfid}; userid=${acc.userid}; token=${acc.token}');
      final bodyBytes = base64Decode(aes.str);
      addReq.contentLength = bodyBytes.length;
      addReq.add(bodyBytes);
      final addResp = await addReq.close().timeout(const Duration(seconds: 25));
      final rawBytes = await addResp.fold<List<int>>([], (a, b) => a..addAll(b));
      Map<String, dynamic> addBody = {};
      try {
        final dec = KugouCrypto.playlistAesDecrypt(base64Str: base64Encode(rawBytes), key: aes.key);
        if (dec is Map) addBody = Map<String, dynamic>.from(dec);
      } catch (_) {
        addBody = parseJson(utf8.decode(rawBytes, allowMalformed: true));
      }
      final ok = _toInt(addBody['status']) == 1 ||
          _toInt(addBody['errcode'] ?? addBody['error_code']) == 0 ||
          (addResp.statusCode >= 200 && addResp.statusCode < 300 && _toInt(addBody['status']) != 0);
      if (!ok) {
        return (
          ok: false,
          instantUpload: instantUpload,
          message: (addBody['msg'] ?? addBody['errmsg'] ?? '写入云盘目录失败').toString(),
        );
      }
      onProgress?.call(CloudUploadProgress(stage: 'done', percent: 100, uploadedBytes: fileSizeBytes, totalBytes: fileSizeBytes));
      return (
        ok: true,
        instantUpload: instantUpload,
        message: instantUpload ? '云端秒传成功' : '上传并入库成功',
      );
    } catch (e) {
      return (ok: false, instantUpload: false, message: '上传失败：$e');
    }
  }

  // =========================================================================
  // KuGou API v1.6.2 Upgrades: Play History Sync, Blacklist, Credits, Listen Together
  // =========================================================================

  /// Sync a valid play event (≥30s) back to official KuGou account listening history.
  Future<bool> reportPlayHistory(Song song) async {
    final acc = _activeAccount;
    final mxid = song.mixSongId ?? 0;
    if (acc == null || acc.token.isEmpty || mxid <= 0) return false;
    try {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final res = await _request(
        path: '/playhistory/v1/upload_songs',
        method: 'POST',
        params: {'plat': 3},
        jsonBody: {
          'songs': [
            {'mxid': mxid, 'op': 1, 'ot': nowSec, 'pc': 1},
          ],
          'token': acc.token,
          'userid': int.tryParse(acc.userid) ?? 0,
        },
      );
      return _toInt(res.body['status']) == 1 ||
          _toInt(res.body['errcode'] ?? res.body['error_code']) == 0;
    } catch (_) {
      return false;
    }
  }

  /// Fetch official KuGou content blacklist (`label`: `'song'` | `'singer'`).
  Future<List<Map<String, dynamic>>> getBlacklist({
    String label = 'song',
    int page = 1,
    int pageSize = 100,
  }) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty) return const [];
    final isSinger = label == 'singer';
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final pHex = KugouCrypto.rsaEncryptPkcs1Hex(
        {'clienttime': nowSec, 'token': acc.token},
        isLite: true,
      );
      final res = await _request(
        baseUrl: 'https://relationuser.kugou.com',
        path: '/v2/get_list_items',
        method: 'POST',
        extraHeaders: {'KG-TID': '473'},
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'source': isSinger ? 4 : 3,
          'label': isSinger ? 'singer' : 'song',
          'p': pHex,
          'page': page,
          'pagesize': pageSize.clamp(1, 500),
        },
      );
      final data = res.body['data'];
      final rawList = (data is Map ? (data['list'] ?? data['items']) : data);
      if (rawList is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final key = (isSinger
                ? (item['singer_k'] ?? item['k'] ?? '')
                : (item['song_k'] ?? item['k'] ?? ''))
            .toString()
            .trim();
        if (key.isEmpty) continue;
        final rawV = (isSinger
                ? (item['singer_v'] ?? item['v'] ?? '')
                : (item['song_v'] ?? item['v'] ?? ''))
            .toString();
        Map<String, dynamic> meta = const {};
        if (rawV.startsWith('{')) {
          try {
            final decoded = jsonDecode(rawV);
            if (decoded is Map) meta = Map<String, dynamic>.from(decoded);
          } catch (_) {}
        }
        out.add({
          'label': isSinger ? 'singer' : 'song',
          'key': key,
          'name': (meta['n'] ?? rawV).toString().trim().isEmpty
              ? key
              : (meta['n'] ?? rawV).toString().trim(),
          'mixSongId': (meta['m'] ?? '').toString(),
          'addedAt': int.tryParse('${meta['t'] ?? item['t'] ?? 0}') ?? 0,
        });
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Add or remove a song/artist from official KuGou blacklist.
  Future<({bool ok, String message})> editBlacklist({
    required String label, // 'song' | 'singer'
    required bool isDelete,
    String? hash,
    String? mixSongId,
    String? singerId,
    required String name,
  }) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty) {
      return (ok: false, message: '请先登录酷狗账号');
    }
    final isSinger = label == 'singer';
    final key = isSinger
        ? (singerId ?? '').trim()
        : (hash ?? '').trim().toLowerCase();
    if (key.isEmpty) {
      return (ok: false, message: isSinger ? '缺少歌手 ID' : '缺少歌曲哈希');
    }
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final pHex = KugouCrypto.rsaEncryptPkcs1Hex(
        {'clienttime': nowSec, 'token': acc.token},
        isLite: true,
      );
      final item = isSinger
          ? {
              'k': key,
              'v': jsonEncode({'n': name, 't': '$nowSec'}),
            }
          : {
              'k': key,
              'v': jsonEncode({
                'n': name,
                'm': mixSongId ?? '',
                't': '$nowSec',
              }),
            };
      final res = await _request(
        baseUrl: 'https://relationuser.kugou.com',
        path: '/v1/edit_list_items',
        method: 'POST',
        extraHeaders: {'KG-TID': '473'},
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'source': isSinger ? 4 : 3,
          'label': isSinger ? 'singer' : 'song',
          'items': [item],
          'action': isDelete ? 'delete' : 'add',
          'p': pHex,
        },
      );
      final ok = _toInt(res.body['status']) == 1;
      return (
        ok: ok,
        message: ok
            ? (isDelete ? '已移出黑名单' : '已加入黑名单，后续推荐与播放将自动跳过')
            : (res.body['error_msg'] ?? res.body['errmsg'] ?? '黑名单更新失败')
                .toString(),
      );
    } catch (e) {
      return (ok: false, message: '网络异常：$e');
    }
  }

  /// Fetch complete song production credits & acoustic specs (`/kmr/v2/audio`).
  Future<Map<String, dynamic>> getSongCredits(Song song) async {
    final result = <String, dynamic>{
      'title': song.title,
      'artist': song.artist,
      'album': song.album,
      'hash': song.hash,
      'mixSongId': song.mixSongId ?? 0,
      'publishDate': '',
      'company': '',
      'language': '',
      'bpm': '',
      'authors': <Map<String, String>>[],
      'specs': <String>[],
    };
    final mxid = song.mixSongId ?? 0;
    if (mxid <= 0) return result;
    try {
      final res = await _request(
        path: '/kmr/v2/audio',
        method: 'POST',
        extraHeaders: {
          'x-router': 'openapi.kugou.com',
          'KG-TID': '238',
        },
        jsonBody: {
          'data': [
            {'entity_id': mxid},
          ],
          'fields': 'base,audio_info,authors,album_info,lyric',
        },
      );
      final data = res.body['data'];
      final first = (data is List && data.isNotEmpty && data.first is Map)
          ? Map<String, dynamic>.from(data.first as Map)
          : (data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{});
      final base = first['base'] is Map ? Map<String, dynamic>.from(first['base'] as Map) : const <String, dynamic>{};
      final albumInfo = first['album_info'] is Map ? Map<String, dynamic>.from(first['album_info'] as Map) : const <String, dynamic>{};
      final audioInfo = first['audio_info'] is Map ? Map<String, dynamic>.from(first['audio_info'] as Map) : const <String, dynamic>{};

      result['publishDate'] = (albumInfo['publish_date'] ?? base['publish_date'] ?? '').toString().trim();
      result['company'] = (albumInfo['publish_company'] ?? base['company'] ?? '').toString().trim();
      result['language'] = (base['language'] ?? albumInfo['language'] ?? '').toString().trim();

      final specs = <String>[];
      if ((audioInfo['hash_flac'] ?? '').toString().isNotEmpty) specs.add('FLAC 无损');
      if ((audioInfo['hash_high'] ?? '').toString().isNotEmpty) specs.add('Hi-Res 高解析');
      if ((audioInfo['hash_viper_atmos'] ?? '').toString().isNotEmpty) specs.add('蝰蛇全景声');
      if ((audioInfo['hash_viper_clear'] ?? '').toString().isNotEmpty) specs.add('蝰蛇超清母带');
      if ((audioInfo['hash_320'] ?? '').toString().isNotEmpty) specs.add('320kbps HQ');
      result['specs'] = specs;

      final authorsList = <Map<String, String>>[];
      final rawAuthors = first['authors'];
      if (rawAuthors is List) {
        for (final a in rawAuthors) {
          if (a is! Map) continue;
          final name = (a['author_name'] ?? a['name'] ?? '').toString().trim();
          final role = (a['role'] ?? a['identity_name'] ?? '演唱 / 参与').toString().trim();
          if (name.isNotEmpty) {
            authorsList.add({'role': role, 'name': name});
          }
        }
      }
      result['authors'] = authorsList;
    } catch (_) {}
    return result;
  }

  /// Fetch recommended KuGou Listen Together (众乐房) rooms.
  Future<List<Map<String, dynamic>>> getListenTogetherRoomList({
    int page = 1,
    int pageSize = 20,
    String tags = '',
  }) async {
    try {
      final res = await _request(
        path: '/youth/v2/genting/recommend',
        method: 'POST',
        params: {
          'page': math.max(0, page - 1),
          'pagesize': pageSize,
          'loop_pick': 0,
          'tags': tags,
          'room_biz': '1009',
        },
        jsonBody: const {'data': []},
      );
      final data = res.body['data'];
      final list = data is Map ? (data['list'] ?? data['rooms']) : data;
      if (list is! List) return const [];
      return list.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Create a new KuGou Listen Together (众乐房) room.
  Future<({bool ok, String roomId, String message})> createListenTogetherRoom({
    required String roomName,
    int privacy = 2, // 1=public, 2=friends/invite
    String? globalCollectionId,
  }) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty) {
      return (ok: false, roomId: '', message: '请先登录酷狗账号');
    }
    try {
      final passThrough = <String, dynamic>{
        'room_privacy': privacy,
        'cp_notice': 1,
        'room_bg_content': jsonEncode({
          'bg_img': 'https://youthimgbssdl.kugou.com/6e9cdcef8d163d06225d8cbeaa2f1ece.JPEG',
          'room_bg_type': '2',
        }),
        if (privacy == 1 && globalCollectionId != null)
          'global_collection_id': globalCollectionId,
      };
      final res = await _request(
        path: '/rmservice/v1/group/create',
        method: 'POST',
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'token': acc.token,
          'biz': '1009',
          'introduction': roomName.trim().isEmpty ? '${acc.nickname} 的弥音众乐房' : roomName.trim(),
          if (privacy != 1) 'capacity': 8,
          'pass_through_data': passThrough,
        },
      );
      final data = res.body['data'];
      final roomId = (data is Map
              ? (data['groupid'] ?? data['roomid'] ?? data['room_id'] ?? '')
              : '')
          .toString()
          .trim();
      final ok = roomId.isNotEmpty && _toInt(res.body['status']) != 0;
      return (
        ok: ok,
        roomId: roomId,
        message: ok
            ? '众乐房已创建'
            : (res.body['error_msg'] ?? res.body['errmsg'] ?? '创建房间失败').toString(),
      );
    } catch (e) {
      return (ok: false, roomId: '', message: '创建失败：$e');
    }
  }

  Future<({bool ok, String message})> joinListenTogetherRoom(
    String roomId, {
    String biz = '1009',
  }) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty) {
      return (ok: false, message: '请先登录酷狗账号');
    }
    try {
      final res = await _request(
        path: '/rmservice/v1/group/join',
        method: 'POST',
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'token': acc.token,
          'biz': biz,
          'groupid': roomId.trim(),
          'pass_through_data': {'cp_notice': 1},
        },
      );
      final ok = _toInt(res.body['status']) == 1 || _toInt(res.body['errcode']) == 0;
      return (
        ok: ok,
        message: ok
            ? '已加入众乐房'
            : (res.body['error_msg'] ?? res.body['errmsg'] ?? '加入房间失败').toString(),
      );
    } catch (e) {
      return (ok: false, message: '加入异常：$e');
    }
  }

  Future<bool> leaveListenTogetherRoom(String roomId, {String biz = '1009'}) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty) return false;
    try {
      final res = await _request(
        path: '/rmservice/v1/group/leave',
        method: 'POST',
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'token': acc.token,
          'biz': biz,
          'groupid': roomId.trim(),
        },
      );
      return _toInt(res.body['status']) == 1 || _toInt(res.body['errcode']) == 0;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getListenTogetherRoomInfo(
    String roomId, {
    String biz = '1009',
  }) async {
    try {
      final res = await _request(
        path: '/youth/v1/genting/get_musicroom_info',
        method: 'GET',
        params: {'roomid': roomId.trim(), 'biz': biz},
      );
      final data = res.body['data'];
      return data is Map ? Map<String, dynamic>.from(data) : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<List<Map<String, dynamic>>> getListenTogetherRoomMembers(String roomId) async {
    try {
      final res = await _request(
        path: '/youth/v1/genting/get_musicroom_member',
        method: 'GET',
        params: {'roomid': roomId.trim(), 'page': 1, 'pagesize': 60, 'apiver': '3'},
      );
      final data = res.body['data'];
      final list = data is Map ? (data['list'] ?? data['members']) : data;
      if (list is! List) return const [];
      return list.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> sendListenTogetherChat({
    required String roomId,
    required String message,
    String biz = '1009',
  }) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty || message.trim().isEmpty) return false;
    try {
      final res = await _request(
        path: '/rmservice/v1/group/chat',
        method: 'POST',
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'token': acc.token,
          'biz': biz,
          'groupid': roomId.trim(),
          'message': {
            'msgtype': 801,
            'nickname': acc.nickname,
            'img': acc.avatarUrl,
            'alert': message.trim(),
          },
        },
      );
      return _toInt(res.body['status']) == 1 || _toInt(res.body['errcode']) == 0;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> getListenTogetherChatHistory(
    String roomId, {
    String biz = '1009',
  }) async {
    final acc = _activeAccount;
    if (acc == null || acc.token.isEmpty) return const [];
    try {
      final res = await _request(
        path: '/rmservice/v1/group/msg_history',
        method: 'POST',
        jsonBody: {
          'userid': int.tryParse(acc.userid) ?? 0,
          'token': acc.token,
          'biz': biz,
          'groupid': roomId.trim(),
          'maxid': '0',
          'pagesize': '30',
        },
      );
      final data = res.body['data'];
      final list = data is Map ? (data['list'] ?? data['msgs']) : data;
      if (list is! List) return const [];
      return list.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> syncListenTogetherPlayer(String roomId) async {
    try {
      final res = await _request(
        path: '/youth/v1/genting/music_sync_player',
        method: 'POST',
        params: {'roomid': roomId.trim(), 'frm': 2},
        jsonBody: const {},
      );
      final data = res.body['data'];
      return data is Map ? Map<String, dynamic>.from(data) : const {};
    } catch (_) {
      return const {};
    }
  }
}
