import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Bidirectional WebDAV cloud sync 100% compatible with MELUNE v2.9.1 (`melune-sync-v1.json`).
/// Supports Jianguoyun (坚果云), Alist/OpenList, Nextcloud/NAS, and custom WebDAV servers.
class WebDavPreset {
  const WebDavPreset({
    required this.id,
    required this.label,
    required this.placeholderUrl,
    required this.hint,
  });

  final String id;
  final String label;
  final String placeholderUrl;
  final String hint;
}

const kWebDavPresets = <WebDavPreset>[
  WebDavPreset(
    id: 'jianguoyun',
    label: '坚果云',
    placeholderUrl: 'https://dav.jianguoyun.com/dav/MELUNE/',
    hint: '在坚果云网页版「安全选项 → 第三方应用管理」添加应用密码即可',
  ),
  WebDavPreset(
    id: 'alist',
    label: 'Alist / OpenList',
    placeholderUrl: 'https://your-alist.example.com/dav/MELUNE/',
    hint: '填写你的 Alist WebDAV 地址与账号密码，跨设备无缝同步',
  ),
  WebDavPreset(
    id: 'nextcloud',
    label: 'Nextcloud / NAS',
    placeholderUrl: 'https://your-nas.example.com/remote.php/dav/files/user/MELUNE/',
    hint: '兼容群晖 / 威联通 / Nextcloud / OwnCloud 标准 WebDAV 接口',
  ),
  WebDavPreset(
    id: 'custom',
    label: '自定义 WebDAV',
    placeholderUrl: 'https://dav.example.com/MELUNE/',
    hint: '任意标准 WebDAV HTTPS 目录，与原版弥音 v2.9.1 数据完全互通',
  ),
];

@immutable
class WebDavConfig {
  const WebDavConfig({
    this.enabled = false,
    this.preset = 'jianguoyun',
    this.endpointUrl = 'https://dav.jianguoyun.com/dav/MELUNE/',
    this.username = '',
    this.password = '',
    this.autoSyncOnLaunch = false,
    this.lastSyncAt = 0,
    this.lastSyncSummary = '',
  });

  final bool enabled;
  final String preset;
  final String endpointUrl;
  final String username;
  final String password;
  final bool autoSyncOnLaunch;
  final int lastSyncAt;
  final String lastSyncSummary;

  WebDavConfig copyWith({
    bool? enabled,
    String? preset,
    String? endpointUrl,
    String? username,
    String? password,
    bool? autoSyncOnLaunch,
    int? lastSyncAt,
    String? lastSyncSummary,
  }) => WebDavConfig(
    enabled: enabled ?? this.enabled,
    preset: preset ?? this.preset,
    endpointUrl: endpointUrl ?? this.endpointUrl,
    username: username ?? this.username,
    password: password ?? this.password,
    autoSyncOnLaunch: autoSyncOnLaunch ?? this.autoSyncOnLaunch,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    lastSyncSummary: lastSyncSummary ?? this.lastSyncSummary,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'preset': preset,
    'endpointUrl': endpointUrl,
    'username': username,
    'password': password,
    'autoSyncOnLaunch': autoSyncOnLaunch,
    'lastSyncAt': lastSyncAt,
    'lastSyncSummary': lastSyncSummary,
  };

  factory WebDavConfig.fromJson(Map<String, dynamic> j) => WebDavConfig(
    enabled: j['enabled'] == true,
    preset: (j['preset'] ?? 'jianguoyun').toString(),
    endpointUrl: (j['endpointUrl'] ?? 'https://dav.jianguoyun.com/dav/MELUNE/').toString(),
    username: (j['username'] ?? '').toString(),
    password: (j['password'] ?? '').toString(),
    autoSyncOnLaunch: j['autoSyncOnLaunch'] == true,
    lastSyncAt: (j['lastSyncAt'] as num?)?.toInt() ?? 0,
    lastSyncSummary: (j['lastSyncSummary'] ?? '').toString(),
  );
}

class WebDavSyncService {
  WebDavSyncService._();
  static final WebDavSyncService instance = WebDavSyncService._();

  static const _prefKey = 'v3.webdav.config.v1';
  static const _deviceIdKey = 'v3.webdav.deviceId.v1';
  static const _fileName = 'melune-sync-v1.json';

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 20);

  String _normalizeBase(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    return s.endsWith('/') ? s : '$s/';
  }

  String _basicAuth(String user, String pass) =>
      'Basic ${base64Encode(utf8.encode('$user:$pass'))}';

  Future<String> _deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceIdKey) ?? '';
    if (id.isEmpty) {
      id = 'android-v3-${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
      await prefs.setString(_deviceIdKey, id);
    }
    return id;
  }

  Future<WebDavConfig> loadConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.isNotEmpty) {
        return WebDavConfig.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      }
    } catch (_) {}
    return const WebDavConfig();
  }

  Future<void> saveConfig(WebDavConfig cfg) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefKey, jsonEncode(cfg.toJson()));
  }

  Future<({int status, String body})> _request(
    String method,
    String url,
    WebDavConfig cfg, {
    String? body,
    Map<String, String>? extraHeaders,
  }) async {
    final req = await _http.openUrl(method, Uri.parse(url));
    req.headers.set('Authorization', _basicAuth(cfg.username, cfg.password));
    req.headers.set('User-Agent', 'MELUNE-v3/3.0');
    extraHeaders?.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      final bytes = utf8.encode(body);
      req.headers.set('Content-Type', 'application/json; charset=utf-8');
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final resp = await req.close().timeout(const Duration(seconds: 15));
    final text = await utf8.decodeStream(resp);
    return (status: resp.statusCode, body: text);
  }

  Future<({bool ok, String message})> testConnection(WebDavConfig cfg) async {
    final base = _normalizeBase(cfg.endpointUrl);
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      return (ok: false, message: '请输入合法的 WebDAV 地址（https://...）');
    }
    if (cfg.username.trim().isEmpty || cfg.password.isEmpty) {
      return (ok: false, message: '请填写 WebDAV 用户名与应用密码');
    }
    try {
      final probe = await _request(
        'PROPFIND',
        base,
        cfg,
        extraHeaders: {'Depth': '0'},
      );
      if (probe.status == 207 || probe.status == 200) {
        return (ok: true, message: '连接成功，云端目录就绪');
      }
      if (probe.status == 404) {
        final mk = await _request('MKCOL', base, cfg);
        if (mk.status >= 200 && mk.status < 300 || mk.status == 405) {
          return (ok: true, message: '已自动创建 MELUNE 同步目录并连接成功');
        }
      }
      if (probe.status == 401 || probe.status == 403) {
        return (ok: false, message: '鉴权失败（HTTP ${probe.status}），请检查账号或应用密码');
      }
      return (ok: false, message: '服务器返回状态码 HTTP ${probe.status}');
    } catch (e) {
      return (ok: false, message: '连接失败：$e');
    }
  }

  /// Bidirectional merge sync compatible with MELUNE v2.9.1 `melune-sync-v1.json`.
  Future<({bool ok, String message, WebDavConfig updatedConfig})> syncNow(
    MeluneAppState app,
    WebDavConfig cfg,
  ) async {
    final base = _normalizeBase(cfg.endpointUrl);
    if (base.isEmpty || cfg.username.trim().isEmpty || cfg.password.isEmpty) {
      return (ok: false, message: '请先完善 WebDAV 地址、账号和密码', updatedConfig: cfg);
    }

    try {
      // Ensure folder exists
      final check = await _request('PROPFIND', base, cfg, extraHeaders: {'Depth': '0'});
      if (check.status == 404) {
        await _request('MKCOL', base, cfg);
      } else if (check.status == 401 || check.status == 403) {
        return (ok: false, message: '账号或应用密码错误（HTTP ${check.status}）', updatedConfig: cfg);
      }

      final fileUrl = '$base$_fileName';
      Map<String, dynamic> remote = {};
      final getRes = await _request('GET', fileUrl, cfg);
      if (getRes.status == 200 && getRes.body.trim().isNotEmpty) {
        final parsed = jsonDecode(getRes.body);
        if (parsed is Map) {
          remote = Map<String, dynamic>.from(parsed);
        }
      }

      final devId = await _deviceId();
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      // 1. Merge device listening archive shards
      final shards = <String, dynamic>{};
      if (remote['deviceShards'] is Map) {
        shards.addAll(Map<String, dynamic>.from(remote['deviceShards'] as Map));
      }
      final mySongCounts = <String, dynamic>{};
      for (final e in app.songPlayCounts.entries) {
        final meta = app.songArchiveMeta[e.key];
        mySongCounts[e.key] = {
          'title': meta?.title ?? e.key,
          'artist': meta?.artist ?? '',
          'coverUrl': meta?.coverUrl ?? '',
          'count': e.value,
          'lastPlayedAt': nowMs,
        };
      }
      shards[devId] = {
        'deviceId': devId,
        'platform': 'android',
        'totalListeningSec': app.totalListenSeconds,
        'totalPlays': app.totalPlayCount,
        'dailySeconds': app.dailyListenSeconds,
        'songPlayCounts': mySongCounts,
        'updatedAt': nowMs,
      };

      // Merge remote daily seconds into local display if remote has days we lack
      for (final shardVal in shards.values) {
        if (shardVal is Map && shardVal['dailySeconds'] is Map) {
          final ds = shardVal['dailySeconds'] as Map;
          for (final entry in ds.entries) {
            final k = entry.key.toString();
            final sec = (entry.value as num?)?.toInt() ?? 0;
            if ((app.dailyListenSeconds[k] ?? 0) < sec) {
              app.dailyListenSeconds[k] = sec;
            }
          }
        }
      }

      // 2. Merge recent plays
      final mergedRecent = <String, Song>{};
      for (final s in app.recentPlays) {
        final k = s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id;
        mergedRecent[k] = s;
      }
      if (remote['recentPlays'] is List) {
        for (final item in (remote['recentPlays'] as List)) {
          if (item is Map && item['song'] is Map) {
            final s = Song.fromJson(Map<String, dynamic>.from(item['song'] as Map));
            final k = s.hash.isNotEmpty ? s.hash.toLowerCase() : s.id;
            mergedRecent.putIfAbsent(k, () => s);
          }
        }
      }
      final recentOut = mergedRecent.values.take(60).toList();
      if (recentOut.length > app.recentPlays.length) {
        app.recentPlays = recentOut;
      }

      // 3. Apply remote preferences only if remote is newer and present
      final prefsOut = <String, dynamic>{
        'updatedAt': nowMs,
        'eqPreset': app.eqPresetId,
        'eqBands': app.eqBands,
        'transitionMode': app.transitionMode,
        'quality': app.preferredQuality.id,
        'liquidGlassPreset': app.glassPreset.id,
        'volumeLeveling': app.loudnessLeveling,
        'appearance': app.themeMode.name,
        'accentMode': app.accentPreference.id,
      };
      if (remote['preferences'] is Map) {
        final rp = Map<String, dynamic>.from(remote['preferences'] as Map);
        final rTime = (rp['updatedAt'] as num?)?.toInt() ?? 0;
        if (rTime > cfg.lastSyncAt && cfg.lastSyncAt == 0) {
          final q = rp['quality']?.toString();
          if (q != null && q.isNotEmpty) {
            app.preferredQuality = AudioQuality.fromId(q);
          }
          final appMode = rp['appearance']?.toString();
          if (appMode == 'light') app.themeMode = ThemeMode.light;
          if (appMode == 'dark') app.themeMode = ThemeMode.dark;
          if (appMode == 'system') app.themeMode = ThemeMode.system;
        }
      }

      final envelope = {
        'schemaVersion': 1,
        'updatedAt': nowMs,
        'deviceShards': shards,
        'recentPlays': [
          for (final s in recentOut.take(40))
            {'song': s.toJson(), 'playedAt': nowMs},
        ],
        'preferences': prefsOut,
      };

      final putRes = await _request(
        'PUT',
        fileUrl,
        cfg,
        body: jsonEncode(envelope),
      );
      if (putRes.status < 200 || putRes.status >= 300) {
        return (ok: false, message: '上传同步文件失败（HTTP ${putRes.status}）', updatedConfig: cfg);
      }

      final summary = '已同步 ${shards.length} 台设备档案 · ${recentOut.length} 首最近播放';
      final nextCfg = cfg.copyWith(
        enabled: true,
        lastSyncAt: nowMs,
        lastSyncSummary: summary,
      );
      await saveConfig(nextCfg);
      app.showToast('WebDAV 双向同步完成');
      return (ok: true, message: summary, updatedConfig: nextCfg);
    } catch (e) {
      return (ok: false, message: '同步失败：$e', updatedConfig: cfg);
    }
  }
}
