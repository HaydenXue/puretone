import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/services/native/native_bridges.dart';

@immutable
class MirrorProbeResult {
  const MirrorProbeResult({
    required this.id,
    required this.label,
    required this.prefix,
    required this.ok,
    required this.latencyMs,
  });

  final String id;
  final String label;
  final String prefix;
  final bool ok;
  final int latencyMs;
}

@immutable
class OtaReleaseInfo {
  const OtaReleaseInfo({
    required this.tagName,
    required this.name,
    required this.body,
    required this.publishedAt,
    required this.isPrerelease,
    required this.htmlUrl,
    this.apkDownloadUrl = '',
    this.apkName = '',
    this.apkSizeBytes = 0,
    this.sha256 = '',
    this.checkedVia = '',
  });

  final String tagName;
  final String name;
  final String body;
  final String publishedAt;
  final bool isPrerelease;
  final String htmlUrl;
  final String apkDownloadUrl;
  final String apkName;
  final int apkSizeBytes;
  final String sha256;
  final String checkedVia;

  String get cleanVersion =>
      tagName.replaceFirst(RegExp(r'^(?:desktop-|macos-|ios-)?v', caseSensitive: false), '');
}

/// Multi-Node China-Accelerated GitHub Release & `updates/*.json` OTA Engine for MELUNE.
/// 100% wire-compatible with `HaydenXue/puretone@updates` manifests across Android Mobile/Tablet,
/// Android TV, Android Car, Windows, macOS, and iOS.
class OtaUpdateService {
  OtaUpdateService._();
  static final OtaUpdateService instance = OtaUpdateService._();

  static const String currentVersion = '3.0.0-beta.10';
  static const String repoOwner = 'HaydenXue';
  static const String repoName = 'puretone';
  static const String repoSlug = '$repoOwner/$repoName';
  static const String releasesUrl = 'https://github.com/$repoSlug/releases';

  static const List<({String id, String label, String prefix})> mirrors = [
    (id: 'ghproxy-org', label: '国内加速 · gh-proxy', prefix: 'https://gh-proxy.org/'),
    (id: 'ghproxy-cdn', label: '国内加速 · CDN 节点', prefix: 'https://cdn.gh-proxy.org/'),
    (id: 'ghproxy-hk', label: '国内加速 · 香港节点', prefix: 'https://hk.gh-proxy.org/'),
    (id: 'ghproxy-edgeone', label: '国内加速 · EdgeOne', prefix: 'https://edgeone.gh-proxy.org/'),
    (id: 'ghproxy-com', label: '国内加速 · gh-proxy 备用', prefix: 'https://gh-proxy.com/'),
    (id: 'llkk', label: '国内加速 · llkk', prefix: 'https://gh.llkk.cc/'),
    (id: 'wgetla', label: '国内加速 · wget.la', prefix: 'https://wget.la/'),
  ];

  static const List<({String label, String host})> _jsdelivrHosts = [
    (label: 'CDN · fastly', host: 'https://fastly.jsdelivr.net'),
    (label: 'CDN · jsDelivr', host: 'https://cdn.jsdelivr.net'),
    (label: 'CDN · gcore', host: 'https://gcore.jsdelivr.net'),
  ];

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 15);

  static String normalizeMirrorPrefix(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.toLowerCase().startsWith('https://')) return '';
    return trimmed.endsWith('/') ? trimmed : '$trimmed/';
  }

  static String wrapMirror(String prefix, String targetUrl) {
    final p = normalizeMirrorPrefix(prefix);
    if (p.isEmpty || targetUrl.isEmpty) return targetUrl;
    return '$p$targetUrl';
  }

  static String _manifestFileName({
    required String channel,
    required String platform,
  }) {
    final isBeta = channel == 'beta';
    switch (platform) {
      case 'desktop':
        return isBeta ? 'desktop-beta.json' : 'desktop-latest.json';
      case 'macos':
        return isBeta ? 'macos-beta.json' : 'macos-latest.json';
      case 'ios':
        return isBeta ? 'ios-beta.json' : 'ios-latest.json';
      default:
        return isBeta ? 'beta.json' : 'latest.json';
    }
  }

  static String detectRuntimePlatform() {
    if (!kIsWeb) {
      if (Platform.isWindows || Platform.isLinux) return 'desktop';
      if (Platform.isMacOS) return 'macos';
      if (Platform.isIOS) return 'ios';
    }
    return 'android';
  }

  /// Live parallel latency test across all 7 China mirrors + jsDelivr + GitHub direct.
  Future<List<MirrorProbeResult>> benchmarkMirrors({String customMirror = ''}) async {
    const probeTarget = 'https://raw.githubusercontent.com/$repoSlug/updates/beta.json';
    final custom = normalizeMirrorPrefix(customMirror);
    final targets = <({String id, String label, String prefix, String url})>[
      if (custom.isNotEmpty)
        (
          id: 'custom',
          label: '自定义加速节点',
          prefix: custom,
          url: wrapMirror(custom, probeTarget),
        ),
      for (final m in mirrors)
        (
          id: m.id,
          label: m.label,
          prefix: m.prefix,
          url: wrapMirror(m.prefix, probeTarget),
        ),
      (
        id: 'jsdelivr',
        label: 'CDN · fastly',
        prefix: 'https://fastly.jsdelivr.net/',
        url: 'https://fastly.jsdelivr.net/gh/$repoSlug@updates/beta.json',
      ),
      (
        id: 'direct',
        label: 'GitHub Raw 直连',
        prefix: '',
        url: probeTarget,
      ),
    ];

    final results = await Future.wait(targets.map((t) async {
      final sw = Stopwatch()..start();
      try {
        final req = await _http.getUrl(Uri.parse(t.url));
        req.headers.set('User-Agent', 'MELUNE/$currentVersion');
        req.headers.set('Accept', 'application/json');
        final resp = await req.close().timeout(const Duration(seconds: 5));
        final text = await utf8.decodeStream(resp);
        sw.stop();
        final ok = resp.statusCode >= 200 &&
            resp.statusCode < 300 &&
            text.trim().startsWith('{');
        return MirrorProbeResult(
          id: t.id,
          label: t.label,
          prefix: t.prefix,
          ok: ok,
          latencyMs: ok ? sw.elapsedMilliseconds : 9999,
        );
      } catch (_) {
        sw.stop();
        return MirrorProbeResult(
          id: t.id,
          label: t.label,
          prefix: t.prefix,
          ok: false,
          latencyMs: 9999,
        );
      }
    }));
    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });
    return results;
  }

  /// Checks latest release for the chosen channel (`stable` or `beta`) using bounded parallel racing
  /// over Mainland China mirrors, jsDelivr CDN, GitHub Raw, and GitHub Releases API fallback.
  Future<({OtaReleaseInfo? release, bool hasUpdate, String message})> checkForUpdate({
    required String channel,
    required String mirrorMode,
    String customMirror = '',
  }) async {
    var installedVer = currentVersion;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final dev = await MeluneNativeSystem.instance.getDeviceInfo();
        final vn = (dev['versionName'] ?? '').toString().trim();
        if (RegExp(r'^\d+\.\d+\.\d+').hasMatch(vn)) {
          installedVer = vn;
        }
      } catch (_) {}
    }

    final platform = detectRuntimePlatform();
    final isTv = platform == 'android' && MeluneEditionConfig.isCompiledTv;
    final isCar = platform == 'android' && MeluneEditionConfig.isCompiledCar;
    final customPrefix = normalizeMirrorPrefix(customMirror);
    final fileName = _manifestFileName(channel: channel, platform: platform);
    final rawUrl = 'https://raw.githubusercontent.com/$repoSlug/updates/$fileName';
    final fallbackStableRawUrl =
        'https://raw.githubusercontent.com/$repoSlug/updates/${_manifestFileName(channel: 'stable', platform: platform)}';

    final primaryEndpoints = <({String url, String label, String kind})>[];
    final fallbackEndpoints = <({String url, String label, String kind})>[];
    final seen = <String>{};

    void addEp(List<({String url, String label, String kind})> target, String url, String label, String kind) {
      if (url.isEmpty || !seen.add(url)) return;
      target.add((url: url, label: label, kind: kind));
    }

    if (customPrefix.isNotEmpty) {
      addEp(primaryEndpoints, wrapMirror(customPrefix, rawUrl), '自定义加速节点', 'manifest');
    }
    if (mirrorMode != 'direct') {
      for (final m in mirrors) {
        addEp(primaryEndpoints, wrapMirror(m.prefix, rawUrl), m.label, 'manifest');
      }
      for (final cdn in _jsdelivrHosts) {
        addEp(
          primaryEndpoints,
          '${cdn.host}/gh/$repoSlug@updates/$fileName',
          cdn.label,
          'manifest',
        );
      }
    }
    addEp(primaryEndpoints, rawUrl, 'GitHub Raw 直连', 'manifest');

    // Fallbacks: GitHub Releases API + stable manifest fallback for beta channel
    addEp(
      fallbackEndpoints,
      'https://api.github.com/repos/$repoSlug/releases?per_page=15',
      'GitHub Releases API',
      'github-api',
    );
    if (channel == 'beta') {
      addEp(fallbackEndpoints, fallbackStableRawUrl, 'GitHub Raw 稳定兜底', 'manifest');
    }

    int lastStatus = 0;
    Future<OtaReleaseInfo?> evaluate(({String url, String label, String kind}) ep) async {
      try {
        final req = await _http.getUrl(Uri.parse(ep.url));
        req.headers.set('User-Agent', 'MELUNE/$installedVer');
        req.headers.set(
          'Accept',
          ep.kind == 'manifest' ? 'application/json' : 'application/vnd.github+json',
        );
        req.headers.set('Cache-Control', 'no-cache');
        final resp = await req.close().timeout(const Duration(seconds: 6));
        if (resp.statusCode > 0) lastStatus = resp.statusCode;
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          await resp.drain<void>();
          return null;
        }
        final text = await utf8.decodeStream(resp);
        if (ep.kind == 'manifest') {
          return parseManifestPayload(
            text,
            platform: platform,
            isTv: isTv,
            isCar: isCar,
            mirrorMode: mirrorMode,
            customMirror: customPrefix,
            checkedVia: ep.label,
          );
        }
        return parseGitHubReleasesPayload(
          text,
          channel: channel,
          platform: platform,
          isTv: isTv,
          isCar: isCar,
          mirrorMode: mirrorMode,
          customMirror: customPrefix,
          checkedVia: ep.label,
        );
      } catch (_) {
        return null;
      }
    }

    OtaReleaseInfo? resolved;
    for (final tier in [primaryEndpoints, fallbackEndpoints]) {
      for (var i = 0; i < tier.length; i += 4) {
        final batch = tier.sublist(i, (i + 4).clamp(0, tier.length));
        resolved = await _raceBatch(batch, evaluate);
        if (resolved != null) break;
      }
      if (resolved != null) break;
    }

    if (resolved == null) {
      return (
        release: null,
        hasUpdate: false,
        message: lastStatus > 0
            ? '检查更新失败（HTTP $lastStatus），请切换镜像或稍后重试'
            : '更新节点暂时超时，请点击「7 节点测速」或切换直连后重试',
      );
    }

    final isNewer = compareVersions(resolved.cleanVersion, installedVer) > 0;
    return (
      release: resolved,
      hasUpdate: isNewer,
      message: isNewer
          ? '发现新版本 ${resolved.tagName}（经由 ${resolved.checkedVia}）'
          : '当前 v$installedVer 已是最新（经由 ${resolved.checkedVia}）',
    );
  }

  Future<T?> _raceBatch<I, T>(
    List<I> batch,
    Future<T?> Function(I item) worker,
  ) async {
    if (batch.isEmpty) return null;
    final completer = Completer<T?>();
    var remaining = batch.length;
    for (final item in batch) {
      worker(item).then((val) {
        if (!completer.isCompleted && val != null) {
          completer.complete(val);
        } else {
          remaining -= 1;
          if (!completer.isCompleted && remaining <= 0) {
            completer.complete(null);
          }
        }
      }).catchError((_) {
        remaining -= 1;
        if (!completer.isCompleted && remaining <= 0) {
          completer.complete(null);
        }
      });
    }
    return completer.future;
  }

  static String _applyDownloadMirror(
    String rawGithubUrl, {
    required String mirrorMode,
    required String customMirror,
    required String sha256,
  }) {
    final clean = rawGithubUrl.trim();
    if (clean.isEmpty) return '';
    if (mirrorMode == 'direct') return clean;
    final isGithub = clean.startsWith('https://github.com/') ||
        clean.startsWith('https://objects.githubusercontent.com/');
    if (!isGithub) return clean;
    final hasSha = RegExp(r'^[0-9a-f]{64}$', caseSensitive: false).hasMatch(sha256);
    if (!hasSha) return clean;
    final prefix = normalizeMirrorPrefix(customMirror).isNotEmpty
        ? normalizeMirrorPrefix(customMirror)
        : mirrors.first.prefix;
    return wrapMirror(prefix, clean);
  }

  static String _cleanSha256(dynamic raw) {
    final s = (raw ?? '').toString().trim().toLowerCase().replaceFirst('sha256:', '');
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(s) ? s : '';
  }

  @visibleForTesting
  static OtaReleaseInfo? parseManifestPayload(
    String rawBody, {
    required String platform,
    bool isTv = false,
    bool isCar = false,
    String mirrorMode = 'auto',
    String customMirror = '',
    String checkedVia = 'manifest',
  }) {
    try {
      final dec = jsonDecode(rawBody);
      if (dec is! Map) return null;
      final data = Map<String, dynamic>.from(dec);
      final ver = (data['version'] ?? data['tag'] ?? '')
          .toString()
          .trim()
          .replaceFirst(RegExp(r'^(?:desktop-|macos-|ios-)?v', caseSensitive: false), '');
      if (!RegExp(r'^\d+\.\d+\.\d+').hasMatch(ver)) return null;

      final tag = (data['tag'] ?? 'v$ver').toString().trim();
      String fileName = '';
      String rawUrl = '';
      int sizeBytes = 0;
      String sha = '';

      if (platform == 'desktop') {
        fileName = (data['portableFileName'] ?? data['installerFileName'] ?? data['fileName'] ?? '')
            .toString()
            .trim();
        rawUrl = (data['portableDownloadUrl'] ??
                data['installerDownloadUrl'] ??
                data['downloadUrl'] ??
                data['githubDownloadUrl'] ??
                '')
            .toString()
            .trim();
        sizeBytes = ((data['portableSizeBytes'] ?? data['installerSizeBytes'] ?? data['sizeBytes'])
                    as num?)
                ?.toInt() ??
            0;
        sha = _cleanSha256(data['portableSha256'] ?? data['installerSha256'] ?? data['sha256']);
        if (fileName.toLowerCase().endsWith('.apk') || rawUrl.toLowerCase().endsWith('.apk')) {
          return null;
        }
      } else if (platform == 'macos') {
        fileName = (data['arm64FileName'] ?? data['installerFileName'] ?? '').toString().trim();
        rawUrl = (data['arm64DownloadUrl'] ?? data['installerDownloadUrl'] ?? '').toString().trim();
        sizeBytes = ((data['arm64SizeBytes'] ?? data['installerSizeBytes']) as num?)?.toInt() ?? 0;
        sha = _cleanSha256(data['arm64Sha256'] ?? data['installerSha256'] ?? data['sha256']);
      } else if (platform == 'ios') {
        fileName = (data['ipaFileName'] ?? data['fileName'] ?? '').toString().trim();
        rawUrl = (data['ipaDownloadUrl'] ?? data['downloadUrl'] ?? '').toString().trim();
        sizeBytes = ((data['ipaSizeBytes'] ?? data['sizeBytes']) as num?)?.toInt() ?? 0;
        sha = _cleanSha256(data['ipaSha256'] ?? data['sha256']);
      } else {
        // Android: exact edition matching (TV / Car / Mobile arm64)
        if (isTv && (data['tvGithubDownloadUrl'] ?? data['tvApkFileName'] ?? '').toString().isNotEmpty) {
          fileName = (data['tvApkFileName'] ?? '').toString().trim();
          rawUrl = (data['tvGithubDownloadUrl'] ?? data['tvDownloadUrl'] ?? '').toString().trim();
          sizeBytes = (data['tvApkSizeBytes'] as num?)?.toInt() ?? 0;
          sha = _cleanSha256(data['tvApkSha256']);
        } else if (isCar &&
            (data['carGithubDownloadUrl'] ?? data['carApkFileName'] ?? '').toString().isNotEmpty) {
          fileName = (data['carApkFileName'] ?? '').toString().trim();
          rawUrl = (data['carGithubDownloadUrl'] ?? data['carDownloadUrl'] ?? '').toString().trim();
          sizeBytes = (data['carApkSizeBytes'] as num?)?.toInt() ?? 0;
          sha = _cleanSha256(data['carApkSha256']);
        } else {
          fileName = (data['apkFileName'] ?? '').toString().trim();
          rawUrl = (data['githubDownloadUrl'] ?? '').toString().trim();
          sizeBytes = (data['apkSizeBytes'] as num?)?.toInt() ?? 0;
          sha = _cleanSha256(data['apkSha256'] ?? data['sha256']);
        }
      }

      final downloadUrl = _applyDownloadMirror(
        rawUrl,
        mirrorMode: mirrorMode,
        customMirror: customMirror,
        sha256: sha,
      );

      return OtaReleaseInfo(
        tagName: tag,
        name: (data['title'] ?? '弥音 · MELUNE $tag').toString().trim(),
        body: (data['releaseNotes'] ?? data['notes'] ?? '').toString().trim(),
        publishedAt: (data['publishedAt'] ?? '').toString().split('T').first,
        isPrerelease: data['prerelease'] == true || ver.contains('-'),
        htmlUrl: (data['htmlUrl'] ?? '$releasesUrl/tag/$tag').toString().trim(),
        apkDownloadUrl: downloadUrl,
        apkName: fileName,
        apkSizeBytes: sizeBytes,
        sha256: sha,
        checkedVia: checkedVia,
      );
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static OtaReleaseInfo? parseGitHubReleasesPayload(
    String rawBody, {
    required String channel,
    required String platform,
    bool isTv = false,
    bool isCar = false,
    String mirrorMode = 'auto',
    String customMirror = '',
    String checkedVia = 'GitHub Releases API',
  }) {
    try {
      final list = jsonDecode(rawBody);
      if (list is! List || list.isEmpty) return null;

      bool matchesPlatformAsset(String name) {
        final low = name.toLowerCase();
        if (platform == 'desktop') {
          return low.endsWith('.zip') && low.contains('windows') ||
              low.endsWith('.exe') ||
              low.endsWith('.msi');
        }
        if (platform == 'macos') return low.endsWith('.dmg');
        if (platform == 'ios') return low.endsWith('.ipa');
        if (!low.endsWith('.apk')) return false;
        if (isTv) return RegExp(r'(?:^|[-_.])tv(?:[-_.]|\.apk)').hasMatch(low);
        if (isCar) return RegExp(r'(?:^|[-_.])car(?:[-_.]|\.apk)').hasMatch(low);
        return !RegExp(r'(?:^|[-_.])(tv|car)(?:[-_.]|\.apk)').hasMatch(low);
      }

      Map<String, dynamic>? picked;
      Map<String, dynamic>? pickedAsset;
      for (final rawItem in list.whereType<Map>()) {
        final m = Map<String, dynamic>.from(rawItem);
        if (m['draft'] == true) continue;
        final pre = m['prerelease'] == true;
        if (channel == 'stable' && pre) continue;
        final assets = (m['assets'] is List)
            ? (m['assets'] as List).whereType<Map>().map((a) => Map<String, dynamic>.from(a)).toList()
            : const <Map<String, dynamic>>[];
        final matching = assets
            .where((a) => matchesPlatformAsset((a['name'] ?? '').toString()))
            .toList();
        if (matching.isEmpty) continue;
        // Prefer arm64 on Android Mobile; prefer Universal on TV; prefer portable/setup on Windows
        final preferred = matching.firstWhere(
          (a) {
            final n = (a['name'] ?? '').toString().toLowerCase();
            if (platform == 'android' && !isTv && !isCar) return n.contains('arm64');
            return true;
          },
          orElse: () => matching.first,
        );
        picked = m;
        pickedAsset = preferred;
        break;
      }

      if (picked == null) return null;
      final tag = (picked['tag_name'] ?? '').toString().trim();
      final sha = _cleanSha256(pickedAsset?['digest']);
      final rawUrl = (pickedAsset?['browser_download_url'] ?? '').toString().trim();
      final dlUrl = _applyDownloadMirror(
        rawUrl,
        mirrorMode: mirrorMode,
        customMirror: customMirror,
        sha256: sha,
      );

      return OtaReleaseInfo(
        tagName: tag,
        name: (picked['name'] ?? tag).toString().trim(),
        body: (picked['body'] ?? '').toString().trim(),
        publishedAt: (picked['published_at'] ?? '').toString().split('T').first,
        isPrerelease: picked['prerelease'] == true,
        htmlUrl: (picked['html_url'] ?? releasesUrl).toString().trim(),
        apkDownloadUrl: dlUrl,
        apkName: (pickedAsset?['name'] ?? '').toString(),
        apkSizeBytes: (pickedAsset?['size'] as num?)?.toInt() ?? 0,
        sha256: sha,
        checkedVia: checkedVia,
      );
    } catch (_) {
      return null;
    }
  }

  /// Full SemVer 2.0 comparison including numeric pre-release ordering:
  /// `3.0.0 > 3.0.0-rc.1 > 3.0.0-beta.10 > 3.0.0-beta.7 > 2.9.0`.
  static int compareVersions(String a, String b) {
    String clean(String s) => s
        .trim()
        .replaceFirst(RegExp(r'^(?:desktop-|macos-|ios-)?v', caseSensitive: false), '')
        .split('+')
        .first;
    final ca = clean(a);
    final cb = clean(b);

    List<int> core(String s) =>
        s.split('-').first.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pa = core(ca);
    final pb = core(cb);
    final maxCore = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < maxCore; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }

    final idxA = ca.indexOf('-');
    final idxB = cb.indexOf('-');
    final preA = idxA >= 0 ? ca.substring(idxA + 1).split('.') : const <String>[];
    final preB = idxB >= 0 ? cb.substring(idxB + 1).split('.') : const <String>[];
    if (preA.isEmpty && preB.isEmpty) return 0;
    if (preA.isEmpty) return 1;
    if (preB.isEmpty) return -1;

    final maxPre = preA.length > preB.length ? preA.length : preB.length;
    for (var i = 0; i < maxPre; i++) {
      if (i >= preA.length) return -1;
      if (i >= preB.length) return 1;
      final ia = preA[i];
      final ib = preB[i];
      final na = int.tryParse(ia);
      final nb = int.tryParse(ib);
      if (na != null && nb != null) {
        if (na != nb) return na.compareTo(nb);
      } else if (na != null) {
        return -1;
      } else if (nb != null) {
        return 1;
      } else {
        final cmp = ia.compareTo(ib);
        if (cmp != 0) return cmp;
      }
    }
    return 0;
  }
}
