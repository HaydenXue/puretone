import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

void main() => runApp(const MelunePrismLabApp());

/// Chinese / English UiLocalizations for prism_ui components.
class MeluneUiLocalizations implements UiLocalizations {
  const MeluneUiLocalizations();

  @override
  String get back => '返回';
  @override
  String get cancel => '取消';
  @override
  String get clearSearch => '清除搜索';
  @override
  String get close => '关闭';
  @override
  String get copy => '复制';
  @override
  String get cut => '剪切';
  @override
  String get dialog => '对话框';
  @override
  String get hidePassword => '隐藏密码';
  @override
  String get more => '更多';
  @override
  String get noSearchResults => '暂无匹配结果';
  @override
  String get paste => '粘贴';
  @override
  String get reset => '重置';
  @override
  String get select => '选择';
  @override
  String get search => '搜索';
  @override
  String get selectAll => '全选';
  @override
  String get showLess => '收起';
  @override
  String get showMore => '展开';
  @override
  String get showPassword => '显示密码';
  @override
  String get sort => '排序';
  @override
  String get submit => '确定';
}

class _MeluneL10nDelegate extends LocalizationsDelegate<UiLocalizations> {
  const _MeluneL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<UiLocalizations> load(Locale locale) =>
      SynchronousFuture(const MeluneUiLocalizations());

  @override
  bool shouldReload(_MeluneL10nDelegate old) => false;
}

/// Custom music glyphs drawn directly on prism_ui's vector stroke engine.
abstract final class MeluneGlyphs {
  static const discover = Glyph([
    GlyphCircle(12, 12, 8.5, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.6, 8.6, 0.4),
      GlyphVertex(16.2, 12, 0.4),
      GlyphVertex(9.6, 15.4, 0.4),
    ], closed: true),
  ]);

  static const nowPlaying = Glyph([
    GlyphCircle(12, 12, 8.5, role: GlyphRole.line),
    GlyphCircle(12, 12, 2.8, role: GlyphRole.detail),
  ]);

  static const lab = Glyph([
    GlyphPolyline([
      GlyphVertex(5, 7),
      GlyphVertex(19, 7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5, 12),
      GlyphVertex(19, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5, 17),
      GlyphVertex(19, 17),
    ], role: GlyphRole.line),
    GlyphCircle(9, 7, 1.8, role: GlyphRole.detail, solid: true),
    GlyphCircle(15, 12, 1.8, role: GlyphRole.detail, solid: true),
    GlyphCircle(11, 17, 1.8, role: GlyphRole.detail, solid: true),
  ]);

  static const play = Glyph([
    GlyphPolyline([
      GlyphVertex(7.5, 5.5, 0.8),
      GlyphVertex(18.5, 12, 0.8),
      GlyphVertex(7.5, 18.5, 0.8),
    ], closed: true),
  ]);

  static const pause = Glyph([
    GlyphBox(6.5, 5.5, 10.2, 18.5, 1.2),
    GlyphBox(13.8, 5.5, 17.5, 18.5, 1.2),
  ]);

  static const next = Glyph([
    GlyphPolyline([
      GlyphVertex(5.5, 6.2, 0.6),
      GlyphVertex(14.5, 12, 0.6),
      GlyphVertex(5.5, 17.8, 0.6),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(17.5, 6.2),
      GlyphVertex(17.5, 17.8),
    ], role: GlyphRole.line),
  ]);

  static const prev = Glyph([
    GlyphPolyline([
      GlyphVertex(18.5, 6.2, 0.6),
      GlyphVertex(9.5, 12, 0.6),
      GlyphVertex(18.5, 17.8, 0.6),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(6.5, 6.2),
      GlyphVertex(6.5, 17.8),
    ], role: GlyphRole.line),
  ]);
}

@immutable
class DemoTrack {
  const DemoTrack({
    required this.title,
    required this.artist,
    required this.album,
    required this.quality,
    required this.durationSec,
    required this.seedColor,
    required this.accentSecondary,
    required this.lyrics,
  });

  final String title;
  final String artist;
  final String album;
  final String quality;
  final int durationSec;
  final Color seedColor;
  final Color accentSecondary;
  final List<String> lyrics;
}

const kDemoTracks = <DemoTrack>[
  DemoTrack(
    title: 'Star Stealer (Acoustic)',
    artist: '不蓝',
    album: 'Star Stealer',
    quality: 'Hi-Res 24bit',
    durationSec: 185,
    seedColor: Color(0xFF4C7FFF),
    accentSecondary: Color(0xFF38BDF8),
    lyrics: [
      '夜幕低垂时 银河坠落窗台',
      '微风掠过玻璃 折射星海的光彩',
      '我把心事折成纸船 放进星辰的潮汐',
      '在无损声场里 听见每一拍温柔的呼吸',
      '不需要华丽修辞 旋律早已说明一切',
    ],
  ),
  DemoTrack(
    title: '落日胶片 · Sunset Vinyl',
    artist: 'MELUNE Studio',
    album: 'Tahoe Sessions',
    quality: 'FLAC 无损',
    durationSec: 214,
    seedColor: Color(0xFFFA2D48),
    accentSecondary: Color(0xFFFF9F0A),
    lyrics: [
      '晚霞漫过海岸线 唱针轻轻落下',
      '温暖的模拟底噪 把城市喧嚣融化',
      '玻璃杯里的冰块 随着鼓点轻轻摇晃',
      '每一寸光晕都在 120Hz 里自由流淌',
    ],
  ),
  DemoTrack(
    title: '深林微光 · Emerald Mist',
    artist: '北纬三十度',
    album: 'Quiet Acoustics',
    quality: 'DSD64',
    durationSec: 238,
    seedColor: Color(0xFF10B981),
    accentSecondary: Color(0xFF2DD4BF),
    lyrics: [
      '雨滴敲打林间木屋 琴键响起第一声',
      '清澈空气里 泛起祖母绿的柔雾',
      '闭上眼 感受物理级平滑的弹性与静谧',
      '让所有卡顿与闪烁 留在旧时代',
    ],
  ),
  DemoTrack(
    title: '午夜爵士 · Amber Nocturne',
    artist: 'Late Night Quartet',
    album: 'Blue Note 2026',
    quality: 'Hi-Res 96kHz',
    durationSec: 202,
    seedColor: Color(0xFFF59E0B),
    accentSecondary: Color(0xFFFB7185),
    lyrics: [
      '霓虹倒映在雨后的长街',
      '萨克斯在琥珀色光线里低语',
      '拖动半屏抽屉 丝滑回弹零闪烁',
      '这才是音乐播放器应有的手工艺质感',
    ],
  ),
];

class MelunePrismLabApp extends StatefulWidget {
  const MelunePrismLabApp({super.key});

  @override
  State<MelunePrismLabApp> createState() => _MelunePrismLabAppState();
}

class _MelunePrismLabAppState extends State<MelunePrismLabApp> {
  int _tabIndex = 0;
  int _trackIndex = 0;
  bool _isPlaying = true;
  double _progress = 0.34;
  ColorStyle _colorStyle = ColorStyle.tinted;
  ThemeMode _themeMode = ThemeMode.dark;
  bool _ultraGlass = true;
  bool _spatialAudio = true;
  bool _replayGain = true;
  Timer? _tick;

  DemoTrack get _track => kDemoTracks[_trackIndex];

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!_isPlaying || !mounted) return;
      setState(() {
        _progress += 0.5 / _track.durationSec;
        if (_progress >= 1.0) {
          _progress = 0;
          _trackIndex = (_trackIndex + 1) % kDemoTracks.length;
        }
      });
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _selectTrack(int idx) {
    setState(() {
      _trackIndex = idx % kDemoTracks.length;
      _progress = 0.12;
      _isPlaying = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final lightScheme = ColorScheme.fromSeed(
      seedColor: _track.seedColor,
      brightness: Brightness.light,
      style: _colorStyle,
    );
    final darkScheme = ColorScheme.fromSeed(
      seedColor: _track.seedColor,
      brightness: Brightness.dark,
      style: _colorStyle,
    );

    return PrismApp(
      title: 'MELUNE Prism UI Lab (v3.0 Prototype)',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: ThemeData(colorScheme: lightScheme),
      darkTheme: ThemeData(colorScheme: darkScheme),
      liquidGlass: _ultraGlass
          ? LiquidGlassQuality.ultra
          : LiquidGlassQuality.standard,
      remoteFocus: true,
      localizationsDelegates: const [
        _MeluneL10nDelegate(),
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      builder: (context, child) {
        final size = MediaQuery.sizeOf(context);
        return ViewScope(
          size: size,
          isMobile: size.width < 680,
          child: child!,
        );
      },
      home: _MeluneLabShell(
        tabIndex: _tabIndex,
        trackIndex: _trackIndex,
        isPlaying: _isPlaying,
        progress: _progress,
        colorStyle: _colorStyle,
        themeMode: _themeMode,
        ultraGlass: _ultraGlass,
        spatialAudio: _spatialAudio,
        replayGain: _replayGain,
        onSelectTab: (i) => setState(() => _tabIndex = i),
        onSelectTrack: _selectTrack,
        onTogglePlay: () => setState(() => _isPlaying = !_isPlaying),
        onPrev: () => _selectTrack(
          (_trackIndex - 1 + kDemoTracks.length) % kDemoTracks.length,
        ),
        onNext: () => _selectTrack((_trackIndex + 1) % kDemoTracks.length),
        onSeek: (v) => setState(() => _progress = v.clamp(0.0, 1.0)),
        onColorStyleChanged: (s) => setState(() => _colorStyle = s),
        onThemeModeChanged: (m) => setState(() => _themeMode = m),
        onUltraGlassChanged: (v) => setState(() => _ultraGlass = v),
        onSpatialAudioChanged: (v) => setState(() => _spatialAudio = v),
        onReplayGainChanged: (v) => setState(() => _replayGain = v),
      ),
    );
  }
}

class _MeluneLabShell extends StatelessWidget {
  const _MeluneLabShell({
    required this.tabIndex,
    required this.trackIndex,
    required this.isPlaying,
    required this.progress,
    required this.colorStyle,
    required this.themeMode,
    required this.ultraGlass,
    required this.spatialAudio,
    required this.replayGain,
    required this.onSelectTab,
    required this.onSelectTrack,
    required this.onTogglePlay,
    required this.onPrev,
    required this.onNext,
    required this.onSeek,
    required this.onColorStyleChanged,
    required this.onThemeModeChanged,
    required this.onUltraGlassChanged,
    required this.onSpatialAudioChanged,
    required this.onReplayGainChanged,
  });

  final int tabIndex;
  final int trackIndex;
  final bool isPlaying;
  final double progress;
  final ColorStyle colorStyle;
  final ThemeMode themeMode;
  final bool ultraGlass;
  final bool spatialAudio;
  final bool replayGain;
  final ValueChanged<int> onSelectTab;
  final ValueChanged<int> onSelectTrack;
  final VoidCallback onTogglePlay;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final ValueChanged<double> onSeek;
  final ValueChanged<ColorStyle> onColorStyleChanged;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final ValueChanged<bool> onUltraGlassChanged;
  final ValueChanged<bool> onSpatialAudioChanged;
  final ValueChanged<bool> onReplayGainChanged;

  DemoTrack get _track => kDemoTracks[trackIndex];

  void _openAudioSnapSheet(BuildContext context) {
    showSheet<void>(
      context: context,
      props: const SheetProps(detents: [0.56, 0.88]),
      builder: (sheetCtx) {
        final cs = sheetCtx.colorScheme;
        return Surface(
          color: cs.surface,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '音质音效 & Prism 抽屉（iOS 27 SnapSheet）',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '原生 Impeller 物理阻尼 + 双停靠点（56% / 88%），拖拉横条零闪烁、零重排。',
                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 18),
                Card(
                  child: ListRow(
                    title: const Text('Hi-Res 无损串流'),
                    subtitle: Text('当前音源：${_track.quality}'),
                    trailing: Text(
                      '已启用',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  child: ListRow(
                    title: const Text('空间声场卷积（Spatial IR）'),
                    subtitle: const Text('实时低延迟混响渲染'),
                    trailing: Switch(
                      value: spatialAudio,
                      onChanged: onSpatialAudioChanged,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  child: ListRow(
                    title: const Text('响度均衡 (ReplayGain / -14 LUFS)'),
                    subtitle: const Text('自动抹平不同曲目音量落差'),
                    trailing: Switch(
                      value: replayGain,
                      onChanged: onReplayGainChanged,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: TonalButton(
                    label: '完成',
                    onPressed: () => Navigator.of(sheetCtx).maybePop(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final bottomInset = NavigationDock.insetOf(context);
    final isDark = cs.brightness == Brightness.dark;

    return Surface(
      color: cs.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle HCT album aurora background
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.5, -0.75),
                    radius: 1.25,
                    colors: [
                      _track.seedColor.withValues(
                        alpha: colorStyle == ColorStyle.monochrome
                            ? 0.0
                            : (isDark ? 0.30 : 0.16),
                      ),
                      _track.accentSecondary.withValues(
                        alpha: colorStyle == ColorStyle.monochrome
                            ? 0.0
                            : (isDark ? 0.14 : 0.08),
                      ),
                      cs.surface.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Main scrollable screen body
          SafeArea(
            bottom: false,
            child: IndexedStack(
              index: tabIndex,
              children: [
                _buildDiscoverScreen(context, bottomInset + 86),
                _buildNowPlayingScreen(context, bottomInset + 20),
                _buildPrismLabScreen(context, bottomInset + 86),
              ],
            ),
          ),

          // Floating Real-GLSL Liquid Glass MiniPlayer Capsule (above NavigationDock on non-NowPlaying tabs)
          if (tabIndex != 1)
            Positioned(
              left: 16,
              right: 16,
              bottom: bottomInset + 10,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: LiquidGlass(
                    style: LiquidGlassStyle.regular(cs),
                    borderRadius: BorderRadius.circular(22),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onSelectTab(1),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            _AlbumArtSquare(track: _track, size: 42, radius: 12),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${_track.artist} · ${_track.quality}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: onTogglePlay,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: GlyphIcon(
                                  isPlaying
                                      ? MeluneGlyphs.pause
                                      : MeluneGlyphs.play,
                                  size: 20,
                                  color: cs.onSurface,
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: onNext,
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: GlyphIcon(
                                  MeluneGlyphs.next,
                                  size: 20,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Real prism_ui Liquid Glass NavigationDock (GLSL refraction + jelly lens)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: NavigationDock(
              selectedIndex: tabIndex,
              onSelected: onSelectTab,
              destinations: const [
                NavigationDockDestination(
                  glyph: MeluneGlyphs.discover,
                  label: '发现',
                ),
                NavigationDockDestination(
                  glyph: MeluneGlyphs.nowPlaying,
                  label: '正在播放',
                ),
                NavigationDockDestination(
                  glyph: MeluneGlyphs.lab,
                  label: 'Prism 实验',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscoverScreen(BuildContext context, double bottomPad) {
    final cs = context.colorScheme;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 18, 20, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'MELUNE PRISM LAB · v3.0',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '现在就听',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: cs.onSurface,
                        ),
                      ),
                    ],
                  ),
                  TonalButton(
                    label: themeMode == ThemeMode.dark ? '浅色' : '深色',
                    onPressed: () => onThemeModeChanged(
                      themeMode == ThemeMode.dark
                          ? ThemeMode.light
                          : ThemeMode.dark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Live 4-tier HCT ColorStyle switcher (FlClash / prism_ui signature!)
              SegmentedControl<ColorStyle>(
                value: colorStyle,
                onChanged: onColorStyleChanged,
                segments: const [
                  (ColorStyle.tinted, '浸润'),
                  (ColorStyle.vivid, '鲜明'),
                  (ColorStyle.soft, '柔雾'),
                  (ColorStyle.monochrome, '极简'),
                ],
              ),
              const SizedBox(height: 18),

              // Editorial Hero Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      _track.seedColor,
                      _track.accentSecondary,
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    _AlbumArtSquare(track: _track, size: 78, radius: 18),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'IMPELLED GLSL LIQUID GLASS',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: Color(0xCCFFFFFF),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_track.artist} · 点击任意曲目实时切换全站 HCT 色彩体系',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xE6FFFFFF),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              Text(
                '动态取色试听列表',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 10),

              for (var i = 0; i < kDemoTracks.length; i++) ...[
                Card(
                  isSelected: i == trackIndex,
                  onPressed: () => onSelectTrack(i),
                  child: ListRow(
                    leading: _AlbumArtSquare(
                      track: kDemoTracks[i],
                      size: 44,
                      radius: 12,
                    ),
                    title: Text(kDemoTracks[i].title),
                    subtitle: Text(
                      '${kDemoTracks[i].artist} · ${kDemoTracks[i].album}',
                    ),
                    trailing: Text(
                      kDemoTracks[i].quality,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: i == trackIndex
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNowPlayingScreen(BuildContext context, double bottomPad) {
    final cs = context.colorScheme;
    final activeLyricIdx =
        (progress * _track.lyrics.length).floor().clamp(0, _track.lyrics.length - 1);
    final elapsedSec = (_track.durationSec * progress).round();
    String fmt(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(22, 18, 22, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '正在播放 · Impeller 120Hz',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  TonalButton(
                    label: '音质音效抽屉',
                    onPressed: () => _openAudioSnapSheet(context),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              _AlbumArtSquare(track: _track, size: 220, radius: 32),
              const SizedBox(height: 20),

              Text(
                _track.title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_track.artist} · ${_track.quality}',
                style: TextStyle(fontSize: 13.5, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 18),

              // Synchronized lyrics preview
              LiquidGlass(
                style: LiquidGlassStyle.regular(cs),
                borderRadius: BorderRadius.circular(22),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < _track.lyrics.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 240),
                            style: TextStyle(
                              fontSize: i == activeLyricIdx ? 16 : 13.5,
                              fontWeight: i == activeLyricIdx
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: i == activeLyricIdx
                                  ? cs.onSurface
                                  : cs.onSurfaceVariant.withValues(alpha: 0.55),
                            ),
                            child: Text(_track.lyrics[i]),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Native prism_ui Slider
              Slider(value: progress, onChanged: onSeek),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      fmt(elapsedSec),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      fmt(_track.durationSec),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Real GLSL Liquid Glass Transport Capsule
              LiquidGlass(
                style: LiquidGlassStyle.regular(cs),
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        onTap: onPrev,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: GlyphIcon(
                            MeluneGlyphs.prev,
                            size: 24,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      GestureDetector(
                        onTap: onTogglePlay,
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: GlyphIcon(
                            isPlaying ? MeluneGlyphs.pause : MeluneGlyphs.play,
                            size: 24,
                            color: cs.onPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      GestureDetector(
                        onTap: onNext,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: GlyphIcon(
                            MeluneGlyphs.next,
                            size: 24,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrismLabScreen(BuildContext context, double bottomPad) {
    final cs = context.colorScheme;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 18, 20, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Prism UI 原生技术验证台',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '基于 GPL-3.0 chen08209/prism_ui · Flutter 3.50 Impeller GLSL 真实折射着色器',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 18),
              Card(
                child: ListRow(
                  title: const Text('Ultra 级 GLSL 液态玻璃折射'),
                  subtitle: const Text('实时编译 shaders/liquid_glass.frag'),
                  trailing: Switch(
                    value: ultraGlass,
                    onChanged: onUltraGlassChanged,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Card(
                child: ListRow(
                  title: const Text('打开 iOS 27 阻尼 SnapSheet 抽屉'),
                  subtitle: const Text('体验双停靠点弹性回弹与背景层微缩视差'),
                  trailing: TonalButton(
                    label: '弹出体验',
                    onPressed: () => _openAudioSnapSheet(context),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Card(
                child: ListRow(
                  title: const Text('电视遥控器 D-Pad 原生焦点适配器'),
                  subtitle: const Text('PrismApp(remoteFocus: true) 开箱即用'),
                  trailing: Text(
                    '已内置',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: cs.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlbumArtSquare extends StatelessWidget {
  const _AlbumArtSquare({
    required this.track,
    required this.size,
    required this.radius,
  });

  final DemoTrack track;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [track.seedColor, track.accentSecondary],
        ),
        boxShadow: [
          BoxShadow(
            color: track.seedColor.withValues(alpha: 0.34),
            blurRadius: size * 0.24,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: GlyphIcon(
        MeluneGlyphs.nowPlaying,
        size: size * 0.44,
        color: const Color(0xEBFFFFFF),
      ),
    );
  }
}
