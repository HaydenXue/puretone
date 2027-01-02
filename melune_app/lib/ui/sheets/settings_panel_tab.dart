import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/config/compliance_clauses.dart';
import 'package:melune_v3/config/edition_config.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/webdav_sync_service.dart';
import 'package:melune_v3/services/update/ota_update_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/blacklist_sheet.dart';
import 'package:melune_v3/ui/sheets/downloads_manager_sheet.dart';
import 'package:melune_v3/ui/sheets/lyric_workshop_sheet.dart';
import 'package:melune_v3/ui/sheets/melune_connect_sheet.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kAppVersionDisplay = OtaUpdateService.currentVersion;
const _kQqChatGroup = '1136216873';
const _kQqNoticeGroup = '1140527028';
const _kGithubRepoUrl = 'https://github.com/HaydenXue/puretone';
const _kOfficialWebsiteUrl = 'https://melune.eu.cc';
const _kPluginRepoUrl = 'https://github.com/HaydenXue/melune-plugins';

const List<({String id, String label, String prefix})> _kSevenChinaMirrors = [
  (id: 'ghproxy-org', label: '国内加速 · gh-proxy', prefix: 'https://gh-proxy.org/'),
  (id: 'ghproxy-cdn', label: '国内加速 · CDN 节点', prefix: 'https://cdn.gh-proxy.org/'),
  (id: 'ghproxy-hk', label: '国内加速 · 香港节点', prefix: 'https://hk.gh-proxy.org/'),
  (id: 'ghproxy-edgeone', label: '国内加速 · EdgeOne', prefix: 'https://edgeone.gh-proxy.org/'),
  (id: 'ghproxy-com', label: '国内加速 · gh-proxy 备用', prefix: 'https://gh-proxy.com/'),
  (id: 'llkk', label: '国内加速 · llkk', prefix: 'https://gh.llkk.cc/'),
  (id: 'wgetla', label: '国内加速 · wget.la', prefix: 'https://wget.la/'),
];

const List<MeluneComplianceClause> _kComplianceClauses = kMeluneComplianceClauses;

const _kCurrentChangelog = '''
• 弥音接力 2.0 跨端配对彻底修复：根治 Dart HttpClient 分块编码无 Content-Length 导致的空体 403 拒配问题、与 v2.9.1 PC/Android 同账号 HMAC 密钥派生字节级对齐、补齐安卓服务端网页遥控页与登录后密钥实时同步
• 应用内 OTA 检查更新重写：修正仓库指向 HaydenXue/puretone，接入国内 7 节点镜像竞速、jsDelivr CDN、手机/平板/TV/车机/Windows 分端资产自动识别与 SHA-256 校验，老版 v2.9.0 Beta 通道可直接无缝覆盖升级
• 全端品牌名规范化与正式包名统一：去除全部应用名称中的 v3 后缀（弥音 / 弥音 TV / 弥音车机 / MELUNE.exe），同步切换回正式包名实现单图标覆盖升级
• 平板 2560×1440 分层玻璃 120Hz 优化 + iPadOS 右侧嵌套歌单详情栈 + 酷狗云端单曲分轨魔法音效（appid=1005 匿名标准签名）全面实测通过
''';

/// Tab 2 of Personal Center: Authentic MELUNE v2.9.1 5-Category Settings Panel!
/// Search bar + classic 5-category sliding pill bar (`外观 / 音频 / 歌词 / 系统 / 关于`).
class SettingsPanelTab extends StatefulWidget {
  const SettingsPanelTab({super.key, this.onSwitchToPlugins});

  final VoidCallback? onSwitchToPlugins;

  @override
  State<SettingsPanelTab> createState() => _SettingsPanelTabState();
}

class _SettingsPanelTabState extends State<SettingsPanelTab> {
  static const List<({String id, String label, String keywords})> _categories = [
    (
      id: 'appearance',
      label: '外观',
      keywords: '外观 深色 浅色 跟随系统 主题 强调色 静谧蓝 苹果红 极简黑白 动态 降低透明度 液态玻璃 省电 3D 重力 视差 触感 震动 主页 快捷入口 扩展 横向 双列 网格 恢复 隐藏',
    ),
    (
      id: 'audio',
      label: '音频',
      keywords: '音频 音质 流量 无损 FLAC Hi-Res 音效 EQ 空间 多音源 优先级 排序 USB DAC 独占 无缝 淡入淡出 增益 响度 焦点',
    ),
    (
      id: 'lyrics',
      label: '歌词',
      keywords: '歌词 逐字 卡拉OK 整行 翻译 罗马音 景深 虚化 过滤 封面 迷你条 点击跳转 锁屏 灵动岛 蓝牙 车载 桌面 悬浮 横屏 常亮',
    ),
    (
      id: 'system',
      label: '系统',
      keywords: '系统 缓存 清理 快照 方向 旋转 横屏 竖屏 语言 保活 通知 电池 悬浮窗 WebDAV 云同步 坚果云 备份 导入 导出 JSON',
    ),
    (
      id: 'about',
      label: '关于',
      keywords: '关于 弥音 MELUNE HaydenXue Star GitHub 官网 插件源 QQ 交流群 通知群 贡献者 合规 免责 更新 OTA 镜像 测速 下载 安装 诊断',
    ),
  ];

  int _activeCat = 0; // 0=外观, 1=音频, 2=歌词, 3=系统, 4=关于
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  // Audio source priority collapsible
  bool _priorityExpanded = false;

  // System cache & permissions
  int _cacheUsedBytes = 0;
  int _cacheMaxBytes = 2048 * 1024 * 1024;
  int _snapshotBytes = 0;
  bool _permNotif = false;
  bool _permBattery = false;
  bool _permOverlay = false;

  // WebDAV
  WebDavConfig _webdav = const WebDavConfig();
  bool _webdavExpanded = false;
  bool _webdavBusy = false;
  final TextEditingController _wdUrlCtrl = TextEditingController();
  final TextEditingController _wdUserCtrl = TextEditingController();
  final TextEditingController _wdPassCtrl = TextEditingController();

  // OTA & 7-Mirror Racing
  final TextEditingController _customMirrorCtrl = TextEditingController();
  bool _showChangelog = false;
  bool _otaChecking = false;
  bool _mirrorRacing = false;
  OtaReleaseInfo? _latestRelease;
  bool _otaHasUpdate = false;
  String _otaStatusMsg = '';
  List<MirrorProbeResult> _mirrorResults = const [];
  String _fastestMirrorPrefix = 'https://gh-proxy.org/';

  // Live APK Download Progress
  StreamSubscription<Map<String, dynamic>>? _otaSub;
  bool _apkDownloading = false;
  int _apkProgress = 0;
  int _apkReceivedBytes = 0;
  int _apkTotalBytes = 0;
  int _apkSpeedBps = 0;
  String _apkStageMsg = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = MeluneAppScope.of(context);
      _customMirrorCtrl.text = app.customUpdateMirror;
      _refreshSystemStats();
      _loadWebDav();
    });
    _otaSub = MeluneNativeSystem.instance.downloadEvents.listen((ev) {
      if (ev['kind'] != 'ota' || !mounted) return;
      final stage = (ev['stage'] ?? '').toString();
      setState(() {
        _apkProgress = (ev['progress'] as num?)?.toInt() ?? _apkProgress;
        _apkReceivedBytes = (ev['receivedBytes'] as num?)?.toInt() ?? _apkReceivedBytes;
        _apkTotalBytes = (ev['totalBytes'] as num?)?.toInt() ?? _apkTotalBytes;
        _apkSpeedBps = (ev['speedBytesPerSec'] as num?)?.toInt() ?? _apkSpeedBps;
        if (stage == 'downloading') {
          _apkDownloading = true;
          _apkStageMsg = '正在下载安装包…';
        } else if (stage == 'installing') {
          _apkDownloading = false;
          _apkProgress = 100;
          _apkStageMsg = '校验通过，正在唤起系统安装器…';
        } else if (stage == 'error') {
          _apkDownloading = false;
          _apkStageMsg = (ev['error'] ?? '下载失败').toString();
        }
      });
    });
  }

  @override
  void dispose() {
    _otaSub?.cancel();
    _searchCtrl.dispose();
    _wdUrlCtrl.dispose();
    _wdUserCtrl.dispose();
    _wdPassCtrl.dispose();
    _customMirrorCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshSystemStats() async {
    final stats = await MeluneNativePlayer.instance.getAudioCacheStats();
    final notif = await MeluneNativeSystem.instance.checkNotificationPermission();
    final bat = await MeluneNativeSystem.instance.isIgnoringBatteryOptimizations();
    final ov = await MeluneNativeSystem.instance.checkOverlayPermission();
    var snapLen = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in prefs.getKeys()) {
        if (k.contains('recentPlays') || k.contains('playlist') || k.contains('playback.queue')) {
          final v = prefs.get(k);
          if (v is String) snapLen += utf8.encode(v).length;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _cacheUsedBytes = stats.usedBytes;
      _cacheMaxBytes = stats.maxBytes;
      _snapshotBytes = snapLen;
      _permNotif = notif;
      _permBattery = bat;
      _permOverlay = ov;
    });
  }

  Future<void> _loadWebDav() async {
    final cfg = await WebDavSyncService.instance.loadConfig();
    if (!mounted) return;
    setState(() {
      _webdav = cfg;
      _wdUrlCtrl.text = cfg.endpointUrl;
      _wdUserCtrl.text = cfg.username;
      _wdPassCtrl.text = cfg.password;
    });
  }

  String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _raceSevenMirrors(MeluneAppState app) async {
    if (_mirrorRacing) return;
    MeluneNativeSystem.instance.haptic('light');
    setState(() => _mirrorRacing = true);
    const probeUrl =
        'https://raw.githubusercontent.com/HaydenXue/puretone/updates/beta.json';
    final custom = app.customUpdateMirror.trim();
    final nodes = <({String id, String label, String prefix})>[
      if (custom.startsWith('http'))
        (
          id: 'custom',
          label: '自定义镜像节点',
          prefix: custom.endsWith('/') ? custom : '$custom/',
        ),
      ..._kSevenChinaMirrors,
      (id: 'direct', label: 'GitHub 官方直连', prefix: ''),
    ];

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final results = await Future.wait(nodes.map((n) async {
        final sw = Stopwatch()..start();
        try {
          final target = n.prefix.isEmpty ? probeUrl : '${n.prefix}$probeUrl';
          final req = await client.getUrl(Uri.parse(target));
          req.headers.set('User-Agent', 'MELUNE-v3/3.0');
          final resp = await req.close().timeout(const Duration(seconds: 5));
          await resp.drain<void>();
          sw.stop();
          final ok = resp.statusCode >= 200 && resp.statusCode < 400;
          return MirrorProbeResult(
            id: n.id,
            label: n.label,
            prefix: n.prefix,
            ok: ok,
            latencyMs: ok ? sw.elapsedMilliseconds : 9999,
          );
        } catch (_) {
          sw.stop();
          return MirrorProbeResult(
            id: n.id,
            label: n.label,
            prefix: n.prefix,
            ok: false,
            latencyMs: 9999,
          );
        }
      }));
      results.sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
      if (!mounted) return;
      final best = results.where((r) => r.ok).firstOrNull;
      setState(() {
        _mirrorResults = results;
        if (best != null) _fastestMirrorPrefix = best.prefix;
      });
      if (best != null) {
        app.showToast('7 节点竞速完成：最快 ${best.label} (${best.latencyMs}ms)');
      } else {
        app.showToast('暂未探测到可用节点，请检查网络或配置自定义前缀');
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _mirrorRacing = false);
    }
  }

  Future<void> _checkOtaUpdate(MeluneAppState app) async {
    if (_otaChecking) return;
    MeluneNativeSystem.instance.haptic('light');
    setState(() {
      _otaChecking = true;
      _otaStatusMsg = '';
    });
    final res = await OtaUpdateService.instance.checkForUpdate(
      channel: app.updateChannel,
      mirrorMode: app.updateMirrorMode,
      customMirror: app.customUpdateMirror,
    );
    if (!mounted) return;
    setState(() {
      _otaChecking = false;
      _latestRelease = res.release;
      _otaHasUpdate = res.hasUpdate;
      _otaStatusMsg = res.message;
    });
    if (res.hasUpdate && res.release != null) {
      _showOtaModal(context, app, res.release!);
    } else {
      app.showToast(res.message);
    }
  }

  Future<void> _startApkDownloadAndInstall(MeluneAppState app, OtaReleaseInfo release) async {
    if (_apkDownloading) return;
    var targetUrl = release.apkDownloadUrl;
    if (targetUrl.isEmpty || !Platform.isAndroid) {
      final openUrl = targetUrl.isNotEmpty ? targetUrl : release.htmlUrl;
      await MeluneNativeSystem.instance.openExternalUrl(openUrl);
      app.showToast('已在浏览器打开下载链接');
      return;
    }
    // Rewrite URL prefix if user configured custom mirror or fastest raced mirror!
    final rawGhIdx = targetUrl.indexOf('https://github.com/');
    if (rawGhIdx >= 0) {
      final pureGithubUrl = targetUrl.substring(rawGhIdx);
      final custom = app.customUpdateMirror.trim();
      final hasSha = release.sha256.length == 64;
      if (app.updateMirrorMode == 'direct' || !hasSha) {
        targetUrl = pureGithubUrl;
      } else if (custom.startsWith('https://')) {
        final p = custom.endsWith('/') ? custom : '$custom/';
        targetUrl = '$p$pureGithubUrl';
      } else if (_fastestMirrorPrefix.isNotEmpty) {
        targetUrl = '$_fastestMirrorPrefix$pureGithubUrl';
      }
    }

    setState(() {
      _apkDownloading = true;
      _apkProgress = 1;
      _apkReceivedBytes = 0;
      _apkTotalBytes = release.apkSizeBytes;
      _apkSpeedBps = 0;
      _apkStageMsg = '正在连接高速下载节点…';
    });

    final res = await MeluneNativeSystem.instance.downloadAndInstallApk(
      url: targetUrl,
      versionName: release.cleanVersion,
      expectedSha256: release.sha256.isNotEmpty ? release.sha256 : null,
    );
    if (!mounted) return;
    setState(() => _apkDownloading = false);
    if (res.ok) {
      app.showToast(res.message.isNotEmpty ? res.message : '已唤起系统安装器');
    } else if (res.needsInstallPermission) {
      app.showToast(res.message.isNotEmpty ? res.message : '请开启允许安装未知应用权限后重试');
    } else {
      app.showToast(res.error.isNotEmpty ? res.error : '下载安装包失败');
    }
  }

  Future<void> _copyFullDiagnostics(MeluneAppState app) async {
    MeluneNativeSystem.instance.haptic('light');
    final devInfo = await MeluneNativeSystem.instance.getDeviceInfo();
    final hub = app.pluginHub;
    final enabledPlugins = hub.installed.where((p) => p.enabled).map((p) => p.manifest.id).toList();
    final lines = [
      '=== MELUNE v$_kAppVersionDisplay Diagnostics ===',
      'Channel: ${app.updateChannel} | Mirror: ${app.updateMirrorMode} (${app.customUpdateMirror})',
      'Device: ${devInfo['brand'] ?? 'Android'} ${devInfo['model'] ?? ''} (SDK ${devInfo['sdkInt'] ?? '?'})',
      'Theme: ${app.themeMode.name} | Accent: ${app.accentPreference.id} | Glass: ${app.glassPreset.id}',
      'Audio: quality=${app.preferredQuality.id} | cellular=${app.cellularQualityMode} | eq=${app.eqPresetId}',
      'AudioEngine: transition=${app.transitionMode}(${app.transitionDurationMs}ms) | fadeIn=${app.playbackFadeInEnabled} | gain=+${app.outputGainDb}dB | usbDac=${app.exclusiveAudioMode}',
      'SourcePriority: ${app.audioSourcePriority.join(' > ')}',
      'Lyrics: mode=${app.lyricRenderMode} | blur=${app.lyricBlurEnabled} | mini=${app.miniPlayerShowLyrics} | lock=${app.showLockScreenLyrics} | bt=${app.bluetoothCarLyrics} | desktop=${app.desktopLyricsEnabled}',
      'Cache: ${_fmtBytes(_cacheUsedBytes)} / ${app.audioCacheMaxMb < 0 ? '不缓存' : (app.audioCacheMaxMb == 0 ? '无限' : '${app.audioCacheMaxMb}MB')} | Snapshot: ${_fmtBytes(_snapshotBytes)}',
      'KeepAlive: notif=$_permNotif | battery=$_permBattery | overlay=$_permOverlay',
      'Plugins: ${enabledPlugins.length}/${hub.installed.length} enabled | safeMode=${hub.safeMode} | [${enabledPlugins.join(', ')}]',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    app.showToast('已复制完整诊断日志到剪贴板');
  }

  bool _showCategory(int idx) {
    if (_query.isEmpty) return _activeCat == idx;
    return _categories[idx].keywords.toLowerCase().contains(_query.toLowerCase());
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final anyMatch = List.generate(_categories.length, _showCategory).any((v) => v);

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        6,
        16,
        MediaQuery.paddingOf(context).bottom + 40,
      ),
      physics: const BouncingScrollPhysics(),
      children: [
        // Top Frameless Real GLSL Liquid Glass Search Field
        LiquidGlass(
          style: AppleGlass.dropletOf(context),
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.search,
                    size: 16,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      style: TextStyle(fontSize: 13.5, color: ApplePalette.label(context)),
                      decoration: const InputDecoration.collapsed(
                        hintText: '搜索设置项（外观、USB DAC、歌词、接力、黑名单、更新…）',
                      ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _searchCtrl.clear();
                        setState(() => _query = '');
                      },
                      child: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 16,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // Real GLSL Liquid Glass 5-Category Sliding Pill Bar (外观 / 音频 / 歌词 / 系统 / 关于)
        _FiveCategorySlidingBar(
          activeIndex: _activeCat,
          hiddenThumb: _query.isNotEmpty,
          hasUpdateDot: _otaHasUpdate,
          labels: [
            context.tr('settings.catAppearance', '外观'),
            context.tr('settings.catAudio', '音频'),
            context.tr('settings.catLyrics', '歌词'),
            context.tr('settings.catSystem', '系统'),
            context.tr('settings.catAbout', '关于'),
          ],
          onSelected: (idx) {
            MeluneNativeSystem.instance.haptic('selection');
            setState(() {
              _query = '';
              _searchCtrl.clear();
              _activeCat = idx;
            });
            if (idx == 3) _refreshSystemStats();
          },
        ),
        const SizedBox(height: 12),

        if (!anyMatch)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
            decoration: BoxDecoration(
              color: ApplePalette.groupedCard(context),
              borderRadius: BorderRadius.circular(20),
            ),
            alignment: Alignment.center,
            child: Text(
              '未找到与「$_query」相关的设置项',
              style: TextStyle(fontSize: 13.5, color: ApplePalette.secondaryLabel(context)),
            ),
          ),

        if (_showCategory(0)) ...[
          _buildAppearanceCategory(context, app),
          if (_query.isNotEmpty) const SizedBox(height: 14),
        ],
        if (_showCategory(1)) ...[
          _buildAudioCategory(context, app),
          if (_query.isNotEmpty) const SizedBox(height: 14),
        ],
        if (_showCategory(2)) ...[
          _buildLyricsCategory(context, app),
          if (_query.isNotEmpty) const SizedBox(height: 14),
        ],
        if (_showCategory(3)) ...[
          _buildSystemCategory(context, app),
          if (_query.isNotEmpty) const SizedBox(height: 14),
        ],
        if (_showCategory(4)) _buildAboutCategory(context, app),
      ],
    );
  }

  // ==================== CATEGORY 0: 外观 ====================
  Widget _buildAppearanceCategory(BuildContext context, MeluneAppState app) {
    return _SettingsCard(
      children: [
        // 3 Visual Mini-Screen Theme Tiles
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    context.tr('settings.themeTitle', '外观模式'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    switch (app.themeMode) {
                      ThemeMode.system => context.tr('settings.themeSystem', '跟随系统'),
                      ThemeMode.light => context.tr('settings.themeLight', '浅色'),
                      ThemeMode.dark => context.tr('settings.themeDark', '深色'),
                    },
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _MiniScreenThemeTile(
                      mode: ThemeMode.system,
                      label: context.tr('settings.themeSystem', '跟随系统'),
                      selected: app.themeMode == ThemeMode.system,
                      onTap: () => app.setThemeMode(ThemeMode.system),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MiniScreenThemeTile(
                      mode: ThemeMode.light,
                      label: context.tr('settings.themeLight', '浅色'),
                      selected: app.themeMode == ThemeMode.light,
                      onTap: () => app.setThemeMode(ThemeMode.light),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MiniScreenThemeTile(
                      mode: ThemeMode.dark,
                      label: context.tr('settings.themeDark', '深色'),
                      selected: app.themeMode == ThemeMode.dark,
                      onTap: () => app.setThemeMode(ThemeMode.dark),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const AppleHairline(indent: 14),

        // 4 Crystal-Clear Apple Minimalist Accent Orbs (Dynamic / Moonlit Blue / Apple Red / Monochrome)
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('settings.accentTitle', '主题强调色'),
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _AccentOrbTile(
                      label: '封面动态',
                      selected: app.accentPreference == AccentPreference.dynamicAlbum,
                      orbColors: const [
                        Color(0xFFFA2D48),
                        Color(0xFFF59E0B),
                        Color(0xFF10B981),
                        Color(0xFF3B82F6),
                      ],
                      onTap: () => app.setAccentPreference(AccentPreference.dynamicAlbum),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _AccentOrbTile(
                      label: '静谧蓝',
                      selected: app.accentPreference == AccentPreference.moonlitIndigo,
                      orbColors: const [Color(0xFF6B96FF), Color(0xFF3456BE)],
                      onTap: () => app.setAccentPreference(AccentPreference.moonlitIndigo),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _AccentOrbTile(
                      label: '苹果红',
                      selected: app.accentPreference == AccentPreference.appleRed,
                      orbColors: const [Color(0xFFFF4D6D), Color(0xFFFA2D48)],
                      onTap: () => app.setAccentPreference(AccentPreference.appleRed),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _AccentOrbTile(
                      label: '极简黑白',
                      selected: app.accentPreference == AccentPreference.monochrome,
                      orbColors: const [Color(0xFFF2F3F7), Color(0xFF2B2D38)],
                      onTap: () => app.setAccentPreference(AccentPreference.monochrome),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const AppleHairline(indent: 14),

        // Single iOS-Style "Reduce Transparency" Switch (Default = Optimal Crystal Liquid Glass; On = Solid Power-Saver)
        _SwitchRow(
          title: '降低透明度（纯色省电模式）',
          subtitle: '默认开启通透水晶液态玻璃；打开此开关则切换为纯色不透明，极致省电流畅',
          value: app.glassPreset == GlassPreset.off,
          onChanged: (reduceTransparency) => app.setGlassPreset(
            reduceTransparency ? GlassPreset.off : GlassPreset.crystal,
          ),
        ),
        const AppleHairline(indent: 14),

        // Desktop / Workspace Dynamic Album Prism Ambient Wash Toggle
        _SwitchRow(
          title: '工作区专辑动态氛围染色',
          subtitle: '主画布、右栏歌词与底栏随当前播放专辑色柔光呼吸（零模糊开销）',
          value: app.desktopAmbientTint,
          onChanged: app.setDesktopAmbientTint,
        ),
        // 3D Gravity Parallax Toggle (mobile/tablet sensors only — hidden on Desktop PC #156)
        if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) ...[
          const AppleHairline(indent: 14),
          _SwitchRow(
            title: '3D 重力感应景深视差',
            subtitle: '封面与横屏舞台随手持倾角柔和浮动（静止零耗电）',
            value: app.gravity3dParallax,
            onChanged: app.setGravity3dParallax,
          ),
        ],
        const AppleHairline(indent: 14),

        // Built-in Apple iTunes 1400px Master Artwork Auto-Enrichment
        _SwitchRow(
          title: '超清母版封面自动增强',
          subtitle: '自动静默匹配 iTunes 1400px 原画专辑封面并缓存',
          value: app.autoMasterCover,
          onChanged: app.setAutoMasterCover,
        ),
        const AppleHairline(indent: 14),

        // Low-End GPU Smooth Guard
        _SwitchRow(
          title: '低配设备流畅守护模式',
          subtitle: '降低全屏着色器与多层歌词景深模糊开销，老旧机型更丝滑',
          value: app.lowEndGpuGuard,
          onChanged: app.setLowEndGpuGuard,
        ),
        const AppleHairline(indent: 14),

        // Home Quick Hub & Extensions Layout & Restore (Issue #160)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '主页快捷入口与扩展',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          app.hiddenHomeShortcuts.isNotEmpty
                              ? '${app.homeShortcutsLayout == 'grid' ? '双列网格' : '横向滑动'} · 已隐藏 ${app.hiddenHomeShortcuts.length} 项'
                              : '${app.homeShortcutsLayout == 'grid' ? '双列网格' : '横向滑动'} · 全部显示',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.35,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  AppleGlassPillButton(
                    key: const ValueKey('settings_home_shortcuts_layout_btn'),
                    label: '横向 / 双列',
                    height: 30,
                    horizontalPadding: 11,
                    fontSize: 12,
                    onTap: () => app.setHomeShortcutsLayout(
                      app.homeShortcutsLayout == 'grid' ? 'horizontal' : 'grid',
                    ),
                  ),
                ],
              ),
              if (app.hiddenHomeShortcuts.isNotEmpty) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: AppleGlassPillButton(
                    key: const ValueKey('settings_home_shortcuts_restore_btn'),
                    icon: CupertinoIcons.arrow_counterclockwise,
                    label: '一键恢复全部',
                    height: 30,
                    horizontalPadding: 12,
                    fontSize: 12,
                    accentFill: true,
                    onTap: () {
                      app.resetHomeShortcuts();
                      app.showToast('已恢复主页快捷入口与扩展');
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) ...[
          const AppleHairline(indent: 14),
          // Haptic Feedback Toggle (mobile only — hidden on Desktop PC #156)
          _SwitchRow(
            title: '细腻触感反馈（Haptics）',
            subtitle: '导航切换、长按、滑块与播控微震动反馈',
            value: app.hapticsEnabled,
            onChanged: app.setHapticsEnabled,
          ),
        ],
      ],
    );
  }

  // ==================== CATEGORY 1: 音频 ====================
  Widget _buildAudioCategory(BuildContext context, MeluneAppState app) {
    final dacActive = app.exclusiveAudioStatus['active'] == true;
    final dacDevice = (app.exclusiveAudioStatus['deviceName'] ?? '').toString();
    final dacRate = (app.exclusiveAudioStatus['sampleRate'] as num?)?.toInt() ?? 0;

    final eqName = kEqPresets.where((e) => e.id == app.eqPresetId).firstOrNull?.label ?? '自定义';
    final audioBadge = '${app.preferredQuality.label} · $eqName';

    return Column(
      children: [
        // Quick Entry to Full Audio Effect Sheet + AudioSourcePriorityCard
        _SettingsCard(
          children: [
            AppleSpringTap(
              pressedScale: 0.985,
              onTap: () {
                MeluneNativeSystem.instance.haptic('light');
                showAudioEffectSheet(context);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFA2D48), Color(0xFF6366F1)],
                        ),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        CupertinoIcons.slider_horizontal_3,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '音质、空间音效与 10 段均衡器',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            '打开完整声学控制台（云端魔法音效 / IRS / 信号链）',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 112),
                      child: Text(
                        audioBadge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 15,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ],
                ),
              ),
            ),
            const AppleHairline(indent: 14),
            _buildAudioSourcePriorityCard(context, app),
          ],
        ),
        const SizedBox(height: 12),

        // Streaming & Cellular Quality
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '默认流媒体音质（Wi-Fi）',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<AudioQuality>(
                    value: app.preferredQuality,
                    onChanged: app.setPreferredQuality,
                    segments: const [
                      (AudioQuality.standard, '标准'),
                      (AudioQuality.high320, '320K'),
                      (AudioQuality.flac, 'FLAC'),
                      (AudioQuality.hiRes, 'Hi-Res'),
                    ],
                  ),
                  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) ...[
                    const SizedBox(height: 14),
                    Text(
                      '移动数据流量音质',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    AppleGlassSegmentBar<String>(
                      value: app.cellularQualityMode,
                      onChanged: app.setCellularQualityMode,
                      segments: const [
                        ('same', '同 Wi-Fi'),
                        ('128', '省流 128k'),
                        ('320', '高品 320k'),
                        ('flac', '无损'),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // USB DAC (Android only — hidden on Desktop PC #156), Seamless/Crossfade, Resume Fade-In, Loudness & Gain, Focus
        _SettingsCard(
          children: [
            if (!kIsWeb && Platform.isAndroid) ...[
              _SwitchRow(
                title: 'USB DAC 独占 / Bit-Perfect 源码直出',
                subtitle: dacActive
                    ? '直出已激活 · ${dacDevice.isNotEmpty ? dacDevice : 'USB DAC'}${dacRate > 0 ? ' · ${(dacRate / 1000).toStringAsFixed(1)}kHz' : ''}'
                    : 'Android 14+ 绕过系统重采样与混音器，直通外置解码耳放',
                value: app.exclusiveAudioMode,
                onChanged: app.setExclusiveAudioMode,
              ),
              const AppleHairline(indent: 14),
            ],
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '双 Deck 智能切歌过渡（手动与自动均生效）',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final m in const [
                        ('rhythm', '节奏混音'),
                        ('natural', '自然融合'),
                        ('fade', '交叉淡化'),
                        ('gapless', '无缝衔接'),
                        ('off', '关闭'),
                      ])
                        AppleGlassPillButton(
                          label: m.$2,
                          height: 31,
                          horizontalPadding: 11,
                          fontSize: 12,
                          accentFill: app.transitionMode == m.$1,
                          onTap: () => app.setTransitionMode(m.$1),
                        ),
                    ],
                  ),
                  if (app.transitionMode != 'off') ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          '过渡重叠时长',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${(app.transitionDurationMs / 1000).toStringAsFixed(1)} 秒',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.accent(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    AppleGlassSegmentBar<int>(
                      value: const [1500, 2500, 4000, 6000].contains(app.transitionDurationMs)
                          ? app.transitionDurationMs
                          : 2500,
                      onChanged: app.setTransitionDurationMs,
                      segments: const [
                        (1500, '1.5s'),
                        (2500, '2.5s'),
                        (4000, '4.0s'),
                        (6000, '6.0s'),
                      ],
                    ),
                    if (app.transitionMode == 'rhythm' || app.transitionMode == 'natural') ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '智能节拍对齐 (Beat Sync)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                          Switch(
                            value: app.transitionBeatSync,
                            onChanged: app.setTransitionBeatSync,
                          ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '恢复播放柔滑淡入（Resume Fade-in）',
              subtitle: '暂停恢复或切歌起播时柔和推升音量，消除爆音',
              value: app.playbackFadeInEnabled,
              onChanged: app.setPlaybackFadeInEnabled,
            ),
            const AppleHairline(indent: 14),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '输出增益补偿',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<double>(
                    value: app.outputGainDb,
                    onChanged: app.setOutputGainDb,
                    segments: const [
                      (0.0, '0 dB'),
                      (2.5, '+2.5 dB'),
                      (4.5, '+4.5 dB'),
                      (6.0, '+6 dB'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '响度平衡与听感保护',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<String>(
                    value: app.levelingPreset,
                    onChanged: app.setLevelingPreset,
                    segments: const [
                      ('off', '原声关闭'),
                      ('balanced', '均衡 -11 LUFS'),
                      ('night', '深夜柔和'),
                    ],
                  ),
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '忽略短暂音频焦点中断',
              subtitle: '微信提示音或导航播报后不强行暂停音乐播放',
              value: app.ignoreBriefFocusLoss,
              onChanged: app.setIgnoreBriefFocusLoss,
            ),
          ],
        ),
      ],
    );
  }

  /// Re-orderable Up/Down Audio Source Priority Card (`酷狗官方 / 本地无损 / 音乐云盘 / 已装音源插件`).
  Widget _buildAudioSourcePriorityCard(BuildContext context, MeluneAppState app) {
    final pluginResolvers = app.pluginHub.activeAudioResolvers;
    final labelMap = <String, String>{
      'kugou': '酷狗官方',
      'local': '本地无损',
      'cloud': '音乐云盘',
      for (final p in pluginResolvers) p.manifest.id: p.manifest.name,
    };

    final orderedIds = <String>[];
    for (final id in app.audioSourcePriority) {
      if (labelMap.containsKey(id) && !orderedIds.contains(id)) orderedIds.add(id);
    }
    for (final id in labelMap.keys) {
      if (!orderedIds.contains(id)) orderedIds.add(id);
    }

    final firstLabel = labelMap[orderedIds.first] ?? '酷狗官方';
    final accent = ApplePalette.accent(context);

    void moveItem(int index, int delta) {
      final target = index + delta;
      if (target < 0 || target >= orderedIds.length) return;
      final next = List<String>.from(orderedIds);
      final moved = next.removeAt(index);
      next.insert(target, moved);
      MeluneNativeSystem.instance.haptic('selection');
      app.setAudioSourcePriority(next);
    }

    return Column(
      children: [
        AppleSpringTap(
          pressedScale: 0.985,
          onTap: () {
            MeluneNativeSystem.instance.haptic('selection');
            setState(() => _priorityExpanded = !_priorityExpanded);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF3B82F6), Color(0xFF2563EB)],
                    ),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    CupertinoIcons.list_number,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '多音源优先级排序',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: ApplePalette.label(context),
                        ),
                      ),
                      Text(
                        '调整默认解析与自动解灰补位顺位',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '$firstLabel · ${orderedIds.length}源',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                AnimatedRotation(
                  turns: _priorityExpanded ? 0.5 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(
                    CupertinoIcons.chevron_down,
                    size: 15,
                    color: ApplePalette.tertiaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_priorityExpanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '按上下箭头调整播放解析顺位',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        app.setAudioSourcePriority(const ['kugou', 'local', 'cloud']);
                        app.showToast('已恢复默认音源优先级');
                      },
                      child: Text(
                        '恢复默认',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(context),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < orderedIds.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                          child: Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: i == 0 ? accent : ApplePalette.groupedCard(context),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${i + 1}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: i == 0
                                        ? ApplePalette.accentForeground(accent)
                                        : ApplePalette.secondaryLabel(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        labelMap[orderedIds[i]] ?? orderedIds[i],
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: ApplePalette.label(context),
                                        ),
                                      ),
                                    ),
                                    if (i == 0) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: accent.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          '首选',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            color: accent,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              _OrderArrowButton(
                                icon: CupertinoIcons.chevron_up,
                                enabled: i > 0,
                                onTap: () => moveItem(i, -1),
                              ),
                              const SizedBox(width: 5),
                              _OrderArrowButton(
                                icon: CupertinoIcons.chevron_down,
                                enabled: i < orderedIds.length - 1,
                                onTap: () => moveItem(i, 1),
                              ),
                            ],
                          ),
                        ),
                        if (i < orderedIds.length - 1) const AppleHairline(indent: 11),
                      ],
                    ],
                  ),
                ),
                if (pluginResolvers.isEmpty && widget.onSwitchToPlugins != null) ...[
                  const SizedBox(height: 8),
                  AppleSpringTap(
                    onTap: widget.onSwitchToPlugins,
                    child: Text(
                      '前往「插件」安装更多扩展音源以解锁跨平台解灰 ›',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  // ==================== CATEGORY 2: 歌词 ====================
  Widget _buildLyricsCategory(BuildContext context, MeluneAppState app) {
    return Column(
      children: [
        // Quick Card opening showLyricWorkshopSheet
        _SettingsCard(
          children: [
            AppleSpringTap(
              pressedScale: 0.985,
              onTap: () {
                MeluneNativeSystem.instance.haptic('light');
                showLyricWorkshopSheet(context);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFF59E0B), Color(0xFFEF4444)],
                        ),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        CupertinoIcons.music_note_2,
                        size: 16,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '歌词工坊与排版样式',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            '字体、高亮色、对齐方式、时间轴微调与歌词海报',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 15,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ],
                ),
              ),
            ),
            const AppleHairline(indent: 14),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '歌词渲染模式与字号',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<String>(
                    value: app.lyricRenderMode,
                    onChanged: app.setLyricRenderMode,
                    segments: const [
                      ('karaoke', '逐字卡拉OK'),
                      ('line', '整行高亮'),
                    ],
                  ),
                  const SizedBox(height: 9),
                  AppleGlassSegmentBar<double>(
                    value: app.lyricFontScale,
                    onChanged: app.setLyricFontScale,
                    segments: const [
                      (0.88, '紧凑'),
                      (1.0, '标准'),
                      (1.15, '舒展大字'),
                    ],
                  ),
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '显示外语歌词翻译',
              subtitle: '优先展示官方译文或精准双语对照',
              value: app.showTranslation,
              onChanged: (_) => app.toggleTranslation(),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '显示罗马音 / 音译',
              subtitle: '日韩外语歌曲跟唱罗马音注音',
              value: app.showRomanization,
              onChanged: (_) => app.toggleRomanization(),
            ),
            const AppleHairline(indent: 14),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '歌词光学景深虚化',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '采用防马赛克光学曲线，杜绝高倍模糊文字块状感；滑动查阅自动恢复锐利',
                    style: TextStyle(
                      fontSize: 12,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  AppleGlassSegmentBar<String>(
                    value: app.lyricBlurStrength,
                    onChanged: app.setLyricBlurStrength,
                    segments: const [
                      ('off', '关闭(锐利)'),
                      ('gentle', '轻柔光学'),
                      ('cinema', '电影景深'),
                    ],
                  ),
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '自动过滤制作人/版权声明行',
              subtitle: '净化作词、作曲、母带师、发行公司等非正文行',
              value: app.hideCreditsLines,
              onChanged: (_) => app.toggleHideCredits(),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '播放页封面双行歌词预览',
              subtitle: '封面模式底部轻量展示当前与下一句歌词',
              value: app.showCoverLyricsPreview,
              onChanged: (_) => app.toggleCoverLyricsPreview(),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '迷你播放条实时歌词（MiniPlayer）',
              subtitle: '在底部液态玻璃迷你条副行滚动显示当前歌词',
              value: app.miniPlayerShowLyrics,
              onChanged: app.setMiniPlayerShowLyrics,
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '点击歌词跳转进度',
              subtitle: '点按任意歌词行精准定位播放，关闭后仅滑动浏览',
              value: app.lyricSeekMode,
              onChanged: app.setLyricSeekMode,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // External Lyrics (Lockscreen / Live Island / Car Bluetooth) & Desktop Floating Lyrics — Android only (#156)
        if (!kIsWeb && Platform.isAndroid) ...[
          _SettingsCard(
            children: [
              _SwitchRow(
                title: '锁屏 / 灵动岛 / 状态栏实时歌词',
                subtitle: '通过系统媒体会话向锁屏与胶囊推送逐句实时歌词',
                value: app.showLockScreenLyrics,
                onChanged: (v) => app.setExternalLyricsOptions(lockScreen: v),
              ),
              if (app.showLockScreenLyrics) ...[
                const AppleHairline(indent: 14),
                _SwitchRow(
                  title: '灵动岛大字优先显示歌词',
                  subtitle: '开启后主行滚歌词、副行显示「歌名 · 歌手」',
                  value: app.liveLyricPreferTitle,
                  onChanged: (v) => app.setExternalLyricsOptions(liveLyricPreferTitleVal: v),
                ),
              ],
              const AppleHairline(indent: 14),
              _SwitchRow(
                title: '车载蓝牙歌词（AVRCP）',
                subtitle: '连接车载蓝牙音频时同步推送歌词至中控屏与仪表盘',
                value: app.bluetoothCarLyrics,
                onChanged: (v) => app.setExternalLyricsOptions(bluetoothCar: v),
              ),
              const AppleHairline(indent: 14),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '原生桌面悬浮歌词',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              Text(
                                _permOverlay ? '退至桌面自动浮现，支持锁位与双语显示' : '需授予系统悬浮窗权限',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: app.desktopLyricsEnabled,
                          onChanged: (v) async {
                            await app.updateDesktopLyrics(enabled: v);
                            await _refreshSystemStats();
                          },
                        ),
                      ],
                    ),
                    if (app.desktopLyricsEnabled) ...[
                      const SizedBox(height: 12),
                      const AppleHairline(),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: AppleGlassPillButton(
                              icon: CupertinoIcons.eye_fill,
                              label: '预览 3.5 秒',
                              accentFill: true,
                              height: 33,
                              fontSize: 12,
                              onTap: () => MeluneNativeSystem.instance.previewDesktopLyrics(3500),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: AppleGlassPillButton(
                              icon: CupertinoIcons.lock_open_fill,
                              label: '解锁拖动位置',
                              height: 33,
                              fontSize: 12,
                              onTap: () async {
                                await MeluneNativeSystem.instance.unlockDesktopLyrics();
                                app.showToast('桌面歌词已解锁，可自由拖拽');
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _SwitchRow(
                        title: '悬浮双行 / 显示翻译',
                        value: app.desktopLyricsDualLine,
                        compact: true,
                        onChanged: (v) => app.updateDesktopLyrics(dualLine: v),
                    ),
                    const SizedBox(height: 8),
                    AppleGlassSegmentBar<String>(
                      value: app.desktopLyricsStyle,
                      onChanged: (v) => app.updateDesktopLyrics(style: v),
                      segments: const [
                        ('glass', '液态玻璃底'),
                        ('clean', '纯净无框'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    AppleGlassSegmentBar<String>(
                      value: app.desktopLyricsSize,
                      onChanged: (v) => app.updateDesktopLyrics(size: v),
                      segments: const [
                        ('small', '小字'),
                        ('medium', '中字'),
                        ('large', '大字'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    AppleGlassSegmentBar<String>(
                      value: app.desktopLyricsColor,
                      onChanged: (v) => app.updateDesktopLyrics(color: v),
                      segments: const [
                        ('dynamic', '动态'),
                        ('white', '纯白'),
                        ('gold', '鎏金'),
                        ('cyan', '青蓝'),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            _SwitchRow(
              title: '播放页自动横屏',
              subtitle: '横握手机时自动切换为双栏横屏舞台（无需开启系统自动旋转）',
              value: app.autoLandscapeNowPlaying,
              onChanged: app.setAutoLandscapeNowPlaying,
            ),
            const AppleHairline(indent: 14),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '屏幕常亮策略',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<KeepScreenOnMode>(
                    value: app.keepScreenOnMode,
                    onChanged: app.setKeepScreenOnMode,
                    segments: const [
                      (KeepScreenOnMode.off, '关闭'),
                      (KeepScreenOnMode.lyrics, '仅歌词页'),
                      (KeepScreenOnMode.both, '播放与歌词'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        ],
      ],
    );
  }

  // ==================== CATEGORY 3: 系统 ====================
  Widget _buildSystemCategory(BuildContext context, MeluneAppState app) {
    final cacheLimitLabel = app.audioCacheMaxMb < 0
        ? '不缓存（纯在线流式）'
        : (app.audioCacheMaxMb == 0
            ? '无限'
            : (app.audioCacheMaxMb >= 1024
                ? '${app.audioCacheMaxMb ~/ 1024} GB'
                : '${app.audioCacheMaxMb} MB'));
    final cacheRatio = (app.audioCacheMaxMb > 0 && _cacheMaxBytes > 0)
        ? (_cacheUsedBytes / _cacheMaxBytes).clamp(0.0, 1.0)
        : 0.0;
    const cacheStops = <int>[-1, 500, 1024, 2048, 4096, 0];
    final activeCacheStop = cacheStops.contains(app.audioCacheMaxMb) ? app.audioCacheMaxMb : 2048;

    return Column(
      children: [
        // Audio Cache + Playlist Snapshot Cache
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '无损音频磁盘缓存',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            Text(
                              '已用 ${_fmtBytes(_cacheUsedBytes)} / 上限 $cacheLimitLabel',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      AppleGlassPillButton(
                        label: '清理',
                        height: 31,
                        horizontalPadding: 13,
                        fontSize: 12,
                        onTap: () async {
                          await MeluneNativePlayer.instance.clearAudioCache();
                          await _refreshSystemStats();
                          app.showToast('已清理无损音频缓存');
                        },
                      ),
                    ],
                  ),
                  if (app.audioCacheMaxMb > 0) ...[
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(
                        height: 6,
                        child: ColoredBox(
                          color: ApplePalette.subtleFill(context),
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: cacheRatio,
                            child: ColoredBox(color: ApplePalette.accent(context)),
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  AppleGlassSegmentBar<int>(
                    value: activeCacheStop,
                    onChanged: (mb) async {
                      await app.setAudioCacheMaxMb(mb);
                      await _refreshSystemStats();
                      if (mb < 0) {
                        app.showToast('已切换为不缓存听歌（纯在线流式，不写入磁盘音频缓存）');
                      }
                    },
                    segments: const [
                      (-1, '不缓存'),
                      (500, '500M'),
                      (1024, '1G'),
                      (2048, '2G'),
                      (4096, '4G'),
                      (0, '无限'),
                    ],
                  ),
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '歌单与队列快照缓存',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        Text(
                          '已占用 ${_fmtBytes(_snapshotBytes)} · 用于冷启动秒开恢复',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ApplePalette.secondaryLabel(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppleGlassPillButton(
                    label: '清理',
                    height: 31,
                    horizontalPadding: 13,
                    fontSize: 12,
                    onTap: () async {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.remove('v3.recentPlays');
                      await _refreshSystemStats();
                      app.showToast('已清理歌单与快照缓存');
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Orientation Lock, Device Form Factor, App Language
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!MeluneEditionConfig.isFixedEdition &&
                      !kIsWeb &&
                      (Platform.isAndroid || Platform.isIOS)) ...[
                    Text(
                      '屏幕方向锁定',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    AppleGlassSegmentBar<String>(
                      value: app.screenOrientationLock,
                      onChanged: app.setScreenOrientationLock,
                      segments: const [
                        ('auto', '自动旋转'),
                        ('portrait', '锁定竖屏'),
                        ('landscape', '强制横屏'),
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  Text(
                    context.tr('settings.languageTitle', '界面语言'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.tr('settings.languageSub', '选择软件界面显示语言（立即生效，无需重启）'),
                    style: TextStyle(
                      fontSize: 11.5,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<String>(
                    value: app.appLanguage,
                    onChanged: app.setAppLanguage,
                    segments: [
                      ('system', context.tr('settings.langSystem', '跟随系统')),
                      ('zh-CN', '简体中文'),
                      ('zh-TW', '繁體中文'),
                      ('en', 'English'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Background Keep-Alive Health Check (Android only — hidden on Desktop PC #156)
        if (!kIsWeb && Platform.isAndroid) ...[
          _SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 6),
                child: Row(
                  children: [
                    Text(
                      '系统后台保活体检',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: ApplePalette.label(context),
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: (_permNotif && _permBattery)
                            ? const Color(0x1E34C759)
                            : const Color(0x22FF9F0A),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        (_permNotif && _permBattery) ? '保活就绪' : '待完善',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: (_permNotif && _permBattery)
                              ? const Color(0xFF34C759)
                              : const Color(0xFFFF9F0A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _KeepAliveRow(
                title: '通知栏与锁屏播控权限',
                ok: _permNotif,
                onTap: () async {
                  final ok = await MeluneNativeSystem.instance.requestNotificationPermission();
                  if (!ok) await MeluneNativeSystem.instance.openNotificationSettings();
                  await _refreshSystemStats();
                },
              ),
              const AppleHairline(indent: 14),
              _KeepAliveRow(
                title: '忽略电池优化（防息屏断播）',
                ok: _permBattery,
                onTap: () async {
                  await MeluneNativeSystem.instance.openBatteryOptimizationSettings();
                  await _refreshSystemStats();
                },
              ),
              const AppleHairline(indent: 14),
              _KeepAliveRow(
                title: '桌面悬浮歌词权限',
                ok: _permOverlay,
                onTap: () async {
                  await MeluneNativeSystem.instance.openOverlayPermissionSettings();
                  await _refreshSystemStats();
                },
              ),
              const AppleHairline(indent: 14),
              _KeepAliveRow(
                title: '厂商后台自启与防杀白名单',
                ok: true,
                actionLabel: '前往设置',
                onTap: () => MeluneNativeSystem.instance.openOemBackgroundSettings(),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],

        // WebDAV Cloud Sync + Local Token-Free JSON Backup
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _webdavExpanded = !_webdavExpanded),
                    child: Row(
                      children: [
                        Icon(
                          CupertinoIcons.cloud_fill,
                          size: 20,
                          color: ApplePalette.accent(context),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'WebDAV 云同步（互通 v2.9.1）',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                              Text(
                                _webdav.lastSyncSummary.isNotEmpty
                                    ? _webdav.lastSyncSummary
                                    : '坚果云 / Alist / Nextcloud 双向同步听歌档案与偏好',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ApplePalette.secondaryLabel(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          _webdavExpanded
                              ? CupertinoIcons.chevron_up
                              : CupertinoIcons.chevron_down,
                          size: 15,
                          color: ApplePalette.tertiaryLabel(context),
                        ),
                      ],
                    ),
                  ),
                  if (_webdavExpanded) ...[
                    const SizedBox(height: 12),
                    const AppleHairline(),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in kWebDavPresets)
                          AppleGlassPillButton(
                            label: p.label,
                            height: 29,
                            horizontalPadding: 10,
                            fontSize: 11.5,
                            accentFill: _webdav.preset == p.id,
                            onTap: () {
                              setState(() {
                                _webdav = _webdav.copyWith(
                                  preset: p.id,
                                  endpointUrl: p.placeholderUrl,
                                );
                                _wdUrlCtrl.text = p.placeholderUrl;
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _SoftInputField(
                      controller: _wdUrlCtrl,
                      hint: 'WebDAV 目录地址 (https://...)',
                    ),
                    const SizedBox(height: 8),
                    _SoftInputField(
                      controller: _wdUserCtrl,
                      hint: '账号 / 邮箱',
                    ),
                    const SizedBox(height: 8),
                    _SoftInputField(
                      controller: _wdPassCtrl,
                      hint: '应用专用密码',
                      obscureText: true,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AppleGlassPillButton(
                            label: _webdavBusy ? '测试中…' : '测试连接',
                            height: 36,
                            fontSize: 12.5,
                            onTap: _webdavBusy
                                ? () {}
                                : () async {
                                    setState(() => _webdavBusy = true);
                                    final cfg = _webdav.copyWith(
                                      endpointUrl: _wdUrlCtrl.text.trim(),
                                      username: _wdUserCtrl.text.trim(),
                                      password: _wdPassCtrl.text,
                                    );
                                    await WebDavSyncService.instance.saveConfig(cfg);
                                    final r = await WebDavSyncService.instance.testConnection(cfg);
                                    if (!mounted) return;
                                    setState(() {
                                      _webdav = cfg;
                                      _webdavBusy = false;
                                    });
                                    app.showToast(r.message);
                                  },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: AppleGlassPillButton(
                            label: _webdavBusy ? '同步中…' : '立即双向同步',
                            accentFill: true,
                            height: 36,
                            fontSize: 12.5,
                            onTap: _webdavBusy
                                ? () {}
                                : () async {
                                    setState(() => _webdavBusy = true);
                                    final cfg = _webdav.copyWith(
                                      endpointUrl: _wdUrlCtrl.text.trim(),
                                      username: _wdUserCtrl.text.trim(),
                                      password: _wdPassCtrl.text,
                                    );
                                    final r = await WebDavSyncService.instance.syncNow(app, cfg);
                                    if (!mounted) return;
                                    setState(() {
                                      _webdav = r.updatedConfig;
                                      _webdavBusy = false;
                                    });
                                    if (!r.ok) app.showToast(r.message);
                                  },
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本地无 Token 脱敏备份（JSON）',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '备份外观偏好、听歌档案与本地混合歌单，严格排除一切账号凭证',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_up_doc,
                          label: '导出备份 JSON',
                          height: 36,
                          fontSize: 12.5,
                          onTap: () async {
                            final json = app.exportLocalBackupJson();
                            final res = await MeluneNativeSystem.instance.exportTextFile(
                              fileName:
                                  'MELUNE_Backup_${DateTime.now().millisecondsSinceEpoch}.json',
                              text: json,
                              mimeType: 'application/json',
                              usePicker: true,
                            );
                            app.showToast(res.ok ? '已导出本地脱敏备份文件' : res.message);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppleGlassPillButton(
                          icon: CupertinoIcons.arrow_down_doc,
                          label: '导入恢复备份',
                          accentFill: true,
                          height: 36,
                          fontSize: 12.5,
                          onTap: () async {
                            final pick = await MeluneNativeSystem.instance.pickFileText(
                              extensions: const ['json'],
                            );
                            if (pick.cancelled || pick.text.trim().isEmpty) return;
                            await app.importLocalBackupJson(pick.text);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Built-in Core Account Sync, Blacklist, Connect & Downloads Hub
        _SettingsCard(
          children: [
            _SwitchRow(
              title: '听歌时长同步至酷狗官方档案',
              subtitle: '单曲有效聆听 ≥30 秒自动上报酷狗云端听歌历史与时长统计',
              value: app.syncOfficialListenTime,
              onChanged: app.setSyncOfficialListenTime,
            ),
            const AppleHairline(indent: 14),
            AppleSpringTap(
              pressedScale: 0.985,
              onTap: () => showMeluneConnectSheet(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    _SettingsSquircleIcon(
                      icon: CupertinoIcons.dot_radiowaves_left_right,
                      colors: const [Color(0xFF3456BE), Color(0xFF5E8BFF)],
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '弥音接力 2.0（遥控 / 电脑 NAS / WebDAV）',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            '局域网扫码接力播放、串流电脑无损曲库与云端双向同步',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ],
                ),
              ),
            ),
            const AppleHairline(indent: 52),
            AppleSpringTap(
              pressedScale: 0.985,
              onTap: () => showBlacklistSheet(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    _SettingsSquircleIcon(
                      icon: CupertinoIcons.slash_circle_fill,
                      colors: const [Color(0xFF5856D6), Color(0xFF8E8CEB)],
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '官方黑名单管理',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: ApplePalette.label(context),
                            ),
                          ),
                          Text(
                            '已屏蔽 ${app.blacklistedSongs.length} 首歌曲 · ${app.blacklistedArtists.length} 位歌手',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ApplePalette.secondaryLabel(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ],
                ),
              ),
            ),
            if (app.pluginHub.hasMediaDownloader) ...[
              const AppleHairline(indent: 52),
              AppleSpringTap(
                pressedScale: 0.985,
                onTap: () => showDownloadsManagerSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      _SettingsSquircleIcon(
                        icon: CupertinoIcons.arrow_down_circle_fill,
                        colors: const [Color(0xFF30D158), Color(0xFF00C7BE)],
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '无损离线下载管理（插件扩展）',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            Text(
                              '查看进行中与已完成的高解析带标签离线曲目（Music/MELUNE）',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        CupertinoIcons.chevron_right,
                        size: 14,
                        color: ApplePalette.tertiaryLabel(context),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  // ==================== CATEGORY 4: 关于 (致敬原版 v2.9.1 × iOS 27 液态玻璃精炼版) ====================
  Widget _buildAboutCategory(BuildContext context, MeluneAppState app) {
    final accent = ApplePalette.accent(context);
    final dark = ApplePalette.isDark(context);

    return Column(
      children: [
        // 1. Single Cohesive Brand Hero Card (Compact v2.9.1 Layout × iOS 27 Liquid Glass)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          decoration: BoxDecoration(
            gradient: ApplePalette.heroBlueGradient(context),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: dark ? const Color(0x2E8BA8FF) : const Color(0x223456BE),
              width: 0.9,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Brand Identity Row: Left 58px Crescent Emblem + Right Title / Version / Slogan
              Row(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF3456BE).withValues(alpha: dark ? 0.36 : 0.22),
                          blurRadius: 18,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: const MeluneBrandMark(size: 58),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 7,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '弥音 · MELUNE',
                              style: TextStyle(
                                fontSize: 18.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: dark ? 0.22 : 0.13),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                'v$_kAppVersionDisplay',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: accent,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3.5),
                        Text(
                          context.tr('app.slogan', '音乐终会停止，余音却可以绵延。'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: ApplePalette.label(context).withValues(alpha: 0.86),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'GPL-3.0 开源 · 永久免费 · 无广告 · 纯端侧直连',
                          style: TextStyle(
                            fontSize: 11,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 13),
              const AppleHairline(),
              const SizedBox(height: 11),

              // Compact Author Signature Strip
              Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF4B6EE6), Color(0xFF28469E)],
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'HX',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 5,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Hayden Xue',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: ApplePalette.label(context),
                          ),
                        ),
                        Text(
                          '@HaydenXue',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '独立作者',
                    style: TextStyle(
                      fontSize: 11,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 11),

              // Compact 2-Column QQ Group Copy Pills
              Row(
                children: [
                  Expanded(
                    child: AppleSpringTap(
                      pressedScale: 0.97,
                      onTap: () async {
                        MeluneNativeSystem.instance.haptic('light');
                        await Clipboard.setData(const ClipboardData(text: _kQqChatGroup));
                        app.showToast('已复制官方交流群：$_kQqChatGroup');
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                        decoration: BoxDecoration(
                          color: dark ? const Color(0x1CFFFFFF) : const Color(0x99FFFFFF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: dark ? const Color(0x1FFFFFFF) : const Color(0x183456BE),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.chat_bubble_2_fill,
                              size: 13,
                              color: accent,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                '交流 $_kQqChatGroup',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AppleSpringTap(
                      pressedScale: 0.97,
                      onTap: () async {
                        MeluneNativeSystem.instance.haptic('light');
                        await Clipboard.setData(const ClipboardData(text: _kQqNoticeGroup));
                        app.showToast('已复制信息通知群：$_kQqNoticeGroup');
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                        decoration: BoxDecoration(
                          color: dark ? const Color(0x1CFFFFFF) : const Color(0x99FFFFFF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: dark ? const Color(0x1FFFFFFF) : const Color(0x183456BE),
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.bell_fill,
                              size: 13,
                              color: accent,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                '通知 $_kQqNoticeGroup',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: ApplePalette.label(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // 3 Clean Translucent Glass Action Buttons (Star / Website / Plugin Repo — zero clipping!)
              Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.star_fill,
                      label: context.tr('settings.githubStar', 'Star 开源'),
                      accentFill: true,
                      height: 36,
                      horizontalPadding: 8,
                      fontSize: 12,
                      onTap: () {
                        MeluneNativeSystem.instance.haptic('light');
                        MeluneNativeSystem.instance.openExternalUrl(_kGithubRepoUrl);
                      },
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.globe,
                      label: context.tr('settings.website', '官方网站'),
                      height: 36,
                      horizontalPadding: 8,
                      fontSize: 12,
                      onTap: () => MeluneNativeSystem.instance.openExternalUrl(_kOfficialWebsiteUrl),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.sparkles,
                      label: context.tr('settings.pluginRepo', '插件源'),
                      height: 36,
                      horizontalPadding: 8,
                      fontSize: 12,
                      onTap: () => MeluneNativeSystem.instance.openExternalUrl(_kPluginRepoUrl),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Open Source Community, Compliance & Diagnostics Grouped List (no specific personal IDs!)
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('settings.aboutContributorsTitle', '开源共建 · Open Source'),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: ApplePalette.label(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr(
                      'settings.aboutContributorsBody',
                      '感谢每一位提交 Issue、反馈建议与贡献代码的社区成员，欢迎共同建设纯净优雅的弥音开源生态。',
                    ),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.42,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      AppleGlassPillButton(
                        label: '新手任务',
                        accentFill: true,
                        height: 30,
                        horizontalPadding: 12,
                        fontSize: 11.5,
                        onTap: () => MeluneNativeSystem.instance.openExternalUrl(
                          '$_kGithubRepoUrl/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22',
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        label: '贡献者榜',
                        height: 30,
                        horizontalPadding: 12,
                        fontSize: 11.5,
                        onTap: () => MeluneNativeSystem.instance.openExternalUrl(
                          '$_kGithubRepoUrl/graphs/contributors',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const AppleHairline(indent: 14),
            AppleSpringTap(
              pressedScale: 0.985,
              onTap: () => _showComplianceModal(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    _SettingsSquircleIcon(
                      icon: CupertinoIcons.checkmark_shield_fill,
                      colors: const [Color(0xFF3456BE), Color(0xFF6B96FF)],
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        '开源合规与完整法律免责声明',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    Text(
                      '查看',
                      style: TextStyle(fontSize: 12, color: ApplePalette.tertiaryLabel(context)),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 14,
                      color: ApplePalette.tertiaryLabel(context),
                    ),
                  ],
                ),
              ),
            ),
            const AppleHairline(indent: 52),
            AppleSpringTap(
              pressedScale: 0.985,
              onTap: () => _copyFullDiagnostics(app),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    _SettingsSquircleIcon(
                      icon: CupertinoIcons.doc_on_doc_fill,
                      colors: const [Color(0xFF4F5D8C), Color(0xFF7B8BB8)],
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        '一键复制完整环境诊断日志',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: ApplePalette.label(context),
                        ),
                      ),
                    ),
                    Text(
                      'v$_kAppVersionDisplay',
                      style: TextStyle(fontSize: 11.5, color: ApplePalette.tertiaryLabel(context)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // 3. In-App OTA Updater Card + 7-Mirror Racing + Custom Mirror + Collapsible Changelog + Native APK Installer
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '应用内 OTA 更新与 7 节点竞速',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: ApplePalette.label(context),
                              ),
                            ),
                            Text(
                              _otaStatusMsg.isNotEmpty
                                  ? _otaStatusMsg
                                  : '当前版本 v$_kAppVersionDisplay · 免梯子自动竞速加速',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: _otaHasUpdate
                                    ? accent
                                    : ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        icon: CupertinoIcons.arrow_down_circle_fill,
                        label: _otaChecking ? '检查中…' : '检查更新',
                        accentFill: true,
                        height: 34,
                        horizontalPadding: 13,
                        fontSize: 12,
                        onTap: () => _checkOtaUpdate(app),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  AppleGlassSegmentBar<String>(
                    value: app.updateChannel,
                    onChanged: app.setUpdateChannel,
                    segments: const [
                      ('stable', '正式版通道'),
                      ('beta', '测试版通道'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  AppleGlassSegmentBar<String>(
                    value: app.updateMirrorMode,
                    onChanged: app.setUpdateMirrorMode,
                    segments: const [
                      ('auto', '7 节点国内加速'),
                      ('direct', 'GitHub 直连'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _SwitchRow(
                    title: '启动时自动静默检查更新',
                    value: app.autoCheckUpdate,
                    compact: true,
                    onChanged: app.setAutoCheckUpdate,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: _SoftInputField(
                          controller: _customMirrorCtrl,
                          hint: '自定义镜像前缀（如 https://gh-proxy.org/）',
                          onChanged: app.setCustomUpdateMirror,
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassPillButton(
                        icon: CupertinoIcons.speedometer,
                        label: _mirrorRacing ? '竞速中…' : '7 节点测速',
                        height: 38,
                        horizontalPadding: 12,
                        fontSize: 12,
                        onTap: () => _raceSevenMirrors(app),
                      ),
                    ],
                  ),

                  if (_mirrorResults.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        children: [
                          for (final m in _mirrorResults)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: m.ok
                                          ? const Color(0xFF34C759)
                                          : const Color(0xFFFF453A),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      m.label,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: ApplePalette.label(context),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    m.ok ? '${m.latencyMs} ms' : '超时',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: m.ok
                                          ? (m.latencyMs < 700
                                              ? const Color(0xFF34C759)
                                              : const Color(0xFFFF9F0A))
                                          : const Color(0xFFFF453A),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],

                  // Collapsible Changelog
                  const SizedBox(height: 10),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _showChangelog = !_showChangelog),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Row(
                        children: [
                          Icon(CupertinoIcons.doc_text_fill, size: 14, color: accent),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              _showChangelog ? '收起更新日志' : '查看 v$_kAppVersionDisplay 更新日志',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: ApplePalette.label(context),
                              ),
                            ),
                          ),
                          Icon(
                            _showChangelog
                                ? CupertinoIcons.chevron_up
                                : CupertinoIcons.chevron_down,
                            size: 14,
                            color: ApplePalette.tertiaryLabel(context),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showChangelog) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        (_latestRelease != null && _latestRelease!.body.isNotEmpty)
                            ? '${_latestRelease!.tagName} (${_latestRelease!.publishedAt})\n\n${_latestRelease!.body}'
                            : _kCurrentChangelog.trim(),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: ApplePalette.secondaryLabel(context),
                        ),
                      ),
                    ),
                  ],

                  // Live APK Download Progress & Install Card
                  if (_latestRelease != null || _apkDownloading || _apkStageMsg.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: ApplePalette.subtleFill(context),
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_latestRelease != null)
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '发现发布：${_latestRelease!.tagName} · ${_latestRelease!.publishedAt}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                AppleGlassPillButton(
                                  label: _apkDownloading ? '下载中 $_apkProgress%' : '应用内下载安装',
                                  accentFill: true,
                                  height: 31,
                                  horizontalPadding: 12,
                                  fontSize: 11.5,
                                  onTap: _apkDownloading
                                      ? () {}
                                      : () => _startApkDownloadAndInstall(app, _latestRelease!),
                                ),
                              ],
                            ),
                          if (_apkDownloading || _apkStageMsg.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: SizedBox(
                                height: 7,
                                child: ColoredBox(
                                  color: ApplePalette.groupedCard(context),
                                  child: FractionallySizedBox(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: (_apkProgress / 100.0).clamp(0.0, 1.0),
                                    child: ColoredBox(color: accent),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _apkStageMsg,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ApplePalette.secondaryLabel(context),
                                    ),
                                  ),
                                ),
                                if (_apkTotalBytes > 0)
                                  Text(
                                    '${_fmtBytes(_apkReceivedBytes)} / ${_fmtBytes(_apkTotalBytes)}'
                                    '${_apkSpeedBps > 0 ? ' · ${_fmtBytes(_apkSpeedBps)}/s' : ''}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: accent,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showComplianceModal(BuildContext context) {
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => AppleGlassSheetSurface(
        maxHeightFactor: 0.85,
        child: Column(
          children: [
            const AppleSheetGrabber(),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
              child: Row(
                children: [
                  const MeluneBrandMark(size: 38),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '开源合规与法律免责声明',
                          style: TextStyle(
                            fontSize: 17.5,
                            fontWeight: FontWeight.w800,
                            color: ApplePalette.label(ctx),
                          ),
                        ),
                        Text(
                          '弥音 · MELUNE v$_kAppVersionDisplay · GNU GPL-3.0',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ApplePalette.secondaryLabel(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppleGlassCircleButton(
                    icon: CupertinoIcons.xmark,
                    size: 34,
                    iconSize: 15,
                    onTap: () => Navigator.of(ctx).maybePop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  18,
                  6,
                  18,
                  MediaQuery.paddingOf(ctx).bottom + 20,
                ),
                physics: const BouncingScrollPhysics(),
                itemCount: _kComplianceClauses.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  final c = _kComplianceClauses[i];
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: ApplePalette.groupedCard(ctx),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: ApplePalette.cardBorder(ctx)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: ApplePalette.label(ctx),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          c.body,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: ApplePalette.secondaryLabel(ctx),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                8,
                18,
                MediaQuery.paddingOf(ctx).bottom + 14,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      label: '查看 GitHub 源码',
                      height: 42,
                      onTap: () => MeluneNativeSystem.instance.openExternalUrl(_kGithubRepoUrl),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppleGlassPillButton(
                      label: '我知道了',
                      accentFill: true,
                      height: 42,
                      onTap: () => Navigator.of(ctx).maybePop(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showOtaModal(BuildContext context, MeluneAppState app, OtaReleaseInfo release) {
    showCompactSheet<void>(
      context: context,
      builder: (ctx) => AppleGlassSheetSurface(
        compact: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            10,
            20,
            MediaQuery.paddingOf(ctx).bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppleSheetGrabber(),
              const SizedBox(height: 14),
              Row(
                children: [
                  const MeluneBrandMark(size: 42),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '发现新版本 ${release.tagName}',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: ApplePalette.label(ctx),
                          ),
                        ),
                        Text(
                          '发布于 ${release.publishedAt}${release.apkSizeBytes > 0 ? ' · ${_fmtBytes(release.apkSizeBytes)}' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: ApplePalette.secondaryLabel(ctx),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (release.body.isNotEmpty) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 220),
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: ApplePalette.subtleFill(ctx),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      release.body,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: ApplePalette.secondaryLabel(ctx),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: AppleGlassPillButton(
                      label: '稍后再说',
                      height: 44,
                      onTap: () => Navigator.of(ctx).maybePop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AppleGlassPillButton(
                      icon: CupertinoIcons.arrow_down_to_line,
                      label: '立即下载安装',
                      accentFill: true,
                      height: 44,
                      onTap: () {
                        Navigator.of(ctx).maybePop();
                        _startApkDownloadAndInstall(app, release);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== REAL GLSL LIQUID GLASS 5-CATEGORY SLIDING PILL BAR ====================

class _FiveCategorySlidingBar extends StatefulWidget {
  const _FiveCategorySlidingBar({
    required this.activeIndex,
    required this.hiddenThumb,
    required this.hasUpdateDot,
    required this.labels,
    required this.onSelected,
  });

  final int activeIndex;
  final bool hiddenThumb;
  final bool hasUpdateDot;
  final List<String> labels;
  final ValueChanged<int> onSelected;

  @override
  State<_FiveCategorySlidingBar> createState() => _FiveCategorySlidingBarState();
}

class _FiveCategorySlidingBarState extends State<_FiveCategorySlidingBar> {
  double? _dragPos;
  int? _lastDragIndex;

  void _updateDrag(double localDx, double itemW) {
    final maxIdx = (widget.labels.length - 1).toDouble();
    final pos = (localDx / itemW - 0.5).clamp(0.0, maxIdx);
    final rounded = pos.round().clamp(0, widget.labels.length - 1);
    setState(() => _dragPos = pos);
    if (rounded != _lastDragIndex) {
      _lastDragIndex = rounded;
      if (rounded != widget.activeIndex) {
        widget.onSelected(rounded);
      }
    }
  }

  void _endDrag() {
    if (_dragPos == null) return;
    final target = _dragPos!.round().clamp(0, widget.labels.length - 1);
    setState(() {
      _dragPos = null;
      _lastDragIndex = null;
    });
    if (target != widget.activeIndex) {
      widget.onSelected(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = ApplePalette.isDark(context);
    final accent = ApplePalette.accent(context);
    final dragging = _dragPos != null;
    final activePos = (_dragPos ?? widget.activeIndex.toDouble())
        .clamp(0.0, (widget.labels.length - 1).toDouble());
    final highlighted = activePos.round().clamp(0, widget.labels.length - 1);

    return LiquidGlass(
      style: AppleGlass.dropletOf(context),
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final itemW = constraints.maxWidth / widget.labels.length;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (d) {
                  _lastDragIndex = widget.activeIndex;
                  _updateDrag(d.localPosition.dx, itemW);
                },
                onHorizontalDragUpdate: (d) =>
                    _updateDrag(d.localPosition.dx, itemW),
                onHorizontalDragEnd: (_) => _endDrag(),
                onHorizontalDragCancel: _endDrag,
                child: Stack(
                  children: [
                    if (!widget.hiddenThumb)
                      AnimatedPositioned(
                        duration: dragging
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        curve: Curves.easeOutBack,
                        left: itemW * activePos,
                        top: 0,
                        bottom: 0,
                        width: itemW,
                        child: AnimatedScale(
                          scale: dragging ? 1.06 : 1.0,
                          duration: const Duration(milliseconds: 140),
                          curve: Curves.easeOutCubic,
                          child: LiquidGlass(
                            style: AppleGlass.activeLens(
                              context.colorScheme,
                              accent,
                            ),
                            borderRadius: BorderRadius.circular(999),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: dark
                                      ? const Color(0x36FFFFFF)
                                      : accent.withValues(alpha: 0.25),
                                  width: 0.8,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        for (var i = 0; i < widget.labels.length; i++)
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => widget.onSelected(i),
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      widget.labels[i],
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight:
                                            (!widget.hiddenThumb &&
                                                    highlighted == i)
                                                ? FontWeight.w800
                                                : FontWeight.w600,
                                        color: (!widget.hiddenThumb &&
                                                highlighted == i)
                                            ? (dark ? Colors.white : accent)
                                            : ApplePalette.secondaryLabel(
                                                context,
                                              ),
                                      ),
                                    ),
                                    if (i == widget.labels.length - 1 &&
                                        widget.hasUpdateDot) ...[
                                      const SizedBox(width: 3),
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFFF3B30),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SettingsSquircleIcon extends StatelessWidget {
  const _SettingsSquircleIcon({required this.icon, required this.colors});
  final IconData icon;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(9),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 15.5, color: Colors.white),
    );
  }
}

// ==================== VISUAL MINI-SCREEN THEME TILE ====================

class _MiniScreenThemeTile extends StatelessWidget {
  const _MiniScreenThemeTile({
    required this.mode,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return AppleSpringTap(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            height: 58,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected ? accent : ApplePalette.cardBorder(context),
                width: selected ? 1.8 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (mode == ThemeMode.system)
                  Row(
                    children: [
                      Expanded(child: _miniMockup(isDark: false, half: true)),
                      Expanded(child: _miniMockup(isDark: true, half: true)),
                    ],
                  )
                else
                  _miniMockup(isDark: mode == ThemeMode.dark, half: false),
                if (selected)
                  Positioned(
                    right: 5,
                    top: 5,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: Icon(
                        CupertinoIcons.checkmark,
                        size: 10,
                        color: ApplePalette.accentForeground(accent),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? accent : ApplePalette.secondaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniMockup({required bool isDark, required bool half}) {
    return Container(
      color: isDark ? const Color(0xFF14151C) : const Color(0xFFF2F4F9),
      padding: EdgeInsets.symmetric(horizontal: half ? 5 : 9, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: half ? 22 : 36,
            height: 4.5,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF3C4152) : const Color(0xFFD5DBE8),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            height: 16,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF232530) : Colors.white,
              borderRadius: BorderRadius.circular(5),
            ),
          ),
          const SizedBox(height: 5),
          Container(
            width: half ? 16 : 26,
            height: 5,
            decoration: BoxDecoration(
              color: isDark ? const Color(0x666B96FF) : const Color(0x443456BE),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== COLORED ACCENT ORB TILE ====================

class _AccentOrbTile extends StatelessWidget {
  const _AccentOrbTile({
    required this.label,
    required this.selected,
    required this.orbColors,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final List<Color> orbColors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = ApplePalette.accent(context);
    return AppleSpringTap(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: ApplePalette.isDark(context) ? 0.18 : 0.11)
              : ApplePalette.subtleFill(context),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? accent.withValues(alpha: 0.55) : const Color(0x00000000),
            width: 1.4,
          ),
        ),
        child: Column(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: orbColors,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x28000000),
                    blurRadius: 5,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: selected
                  ? const Icon(CupertinoIcons.checkmark, size: 12, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? accent : ApplePalette.label(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ==================== SHARED SMALL SETTINGS WIDGETS ====================

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: ApplePalette.groupedCard(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ApplePalette.cardBorder(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    this.subtitle = '',
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: compact
          ? const EdgeInsets.symmetric(vertical: 4)
          : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: compact ? 13.5 : 14.5,
                    fontWeight: FontWeight.w600,
                    color: ApplePalette.label(context),
                  ),
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      color: ApplePalette.secondaryLabel(context),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _OrderArrowButton extends StatelessWidget {
  const _OrderArrowButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.3,
      child: AppleSpringTap(
        onTap: enabled ? onTap : null,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: ApplePalette.groupedCard(context),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 13, color: ApplePalette.label(context)),
        ),
      ),
    );
  }
}

class _KeepAliveRow extends StatelessWidget {
  const _KeepAliveRow({
    required this.title,
    required this.ok,
    required this.onTap,
    this.actionLabel,
  });

  final String title;
  final bool ok;
  final VoidCallback onTap;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    return AppleSpringTap(
      pressedScale: 0.985,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(
              ok
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.exclamationmark_circle_fill,
              size: 17,
              color: ok ? const Color(0xFF34C759) : const Color(0xFFFF9F0A),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: ApplePalette.label(context),
                ),
              ),
            ),
            Text(
              actionLabel ?? (ok ? '已就绪' : '去开启'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ok
                    ? ApplePalette.secondaryLabel(context)
                    : ApplePalette.accent(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SoftInputField extends StatelessWidget {
  const _SoftInputField({
    required this.controller,
    required this.hint,
    this.obscureText = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscureText;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: ApplePalette.subtleFill(context),
        borderRadius: BorderRadius.circular(13),
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        onChanged: onChanged,
        style: TextStyle(fontSize: 13, color: ApplePalette.label(context)),
        decoration: InputDecoration.collapsed(hintText: hint),
      ),
    );
  }
}
