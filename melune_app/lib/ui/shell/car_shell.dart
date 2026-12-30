import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/models/music_models.dart';
import 'package:melune_v3/services/i18n/melune_i18n.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/services/sync/melune_connect_service.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/now_playing/fluid_backdrop.dart';
import 'package:melune_v3/ui/now_playing/krc_lyrics_view.dart';
import 'package:melune_v3/ui/pages/discover_subpages.dart';
import 'package:melune_v3/ui/pages/home_page.dart';
import 'package:melune_v3/ui/pages/library_page.dart';
import 'package:melune_v3/ui/pages/search_page.dart';
import 'package:melune_v3/ui/sheets/account_settings_sheet.dart';
import 'package:melune_v3/ui/sheets/audio_effect_sheet.dart';
import 'package:melune_v3/ui/sheets/melune_connect_sheet.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 100% Platform-Native Android Automotive / Car Head-Unit Fullscreen Cockpit Shell:
/// - True edge-to-edge fullscreen (immersive system bars hidden natively in MainActivity)
/// - Follows car day / night system brightness automatically (Fixes #71!)
/// - Permanent Left Driving Console (37%): Immediate-sync cover artwork + glove-friendly
///   Prev / Play-Pause / Next / Favorite + PlayMode cycle + Volume -/+ & Audio FX controls
/// - Right Stage (63%): Spacious 120Hz driving lyrics OR `compactEmbedded` Home/Library/FM/Search
///   with ZERO duplicate mobile headers or redundant avatar orbs!
class MeluneCarShell extends StatefulWidget {
  const MeluneCarShell({super.key});

  @override
  State<MeluneCarShell> createState() => _MeluneCarShellState();
}

class _MeluneCarShellState extends State<MeluneCarShell> {
  // 0=驾驶歌词, 1=主页, 2=资料库, 3=漫游电台, 4=搜索
  int _rightTab = 0;
  bool _wired = false;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ValueNotifier<int> _searchNonce = ValueNotifier<int>(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_wired) {
      _wired = true;
      final app = MeluneAppScope.of(context);
      unawaited(MeluneConnectService.instance.bindApp(app, autoResume: true));
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _searchNonce.dispose();
    super.dispose();
  }

  IconData _playModeIcon(PlayMode m) => switch (m) {
        PlayMode.sequence => CupertinoIcons.repeat,
        PlayMode.shuffle => CupertinoIcons.shuffle,
        PlayMode.repeatOne => CupertinoIcons.repeat_1,
      };

  String _playModeShortLabel(PlayMode m) => switch (m) {
        PlayMode.sequence => '顺序',
        PlayMode.shuffle => '随机',
        PlayMode.repeatOne => '单曲',
      };

  void _stepVolume(MeluneAppState app, double delta) {
    MeluneNativeSystem.instance.haptic('selection');
    app.setDesktopVolume((app.desktopVolume + delta).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final song = app.currentSong;
    final durMs = app.effectiveDurationMs;
    final isFav = app.isFavorite(song);
    final isDark = ApplePalette.isDark(context);
    final safe = MediaQuery.paddingOf(context);
    final screenH = MediaQuery.sizeOf(context).height;
    final compact = screenH < 430;
    final artSize = (screenH * (compact ? 0.24 : 0.31)).clamp(70.0, 168.0);
    final btnSize = compact ? 42.0 : 50.0;
    final playBtnSize = compact ? 50.0 : 60.0;
    final coverUrl = app.activeDisplayCoverUrl.isNotEmpty
        ? app.activeDisplayCoverUrl
        : (song?.hdCoverUrl ?? '');

    final consoleBg = isDark ? const Color(0x8E0D1018) : const Color(0xD8F5F7FC);
    final consoleBorder = isDark ? const Color(0x28FFFFFF) : const Color(0x22000000);
    final consolePrimary = isDark ? Colors.white : const Color(0xFF0E1118);
    final consoleSecondary = isDark ? const Color(0xB8FFFFFF) : const Color(0xFF525866);
    final stageBg = _rightTab == 0
        ? const Color(0x36080A12)
        : ApplePalette.canvas(context).withValues(alpha: isDark ? 0.94 : 0.97);

    return Surface(
      color: isDark ? const Color(0xFF06070C) : const Color(0xFFE9EDF6),
      child: Stack(
        fit: StackFit.expand,
        children: [
          MeluneFluidBackdrop(
            colors: app.fluidColors,
            animate: app.isPlaying,
          ),
          IgnorePointer(
            child: ColoredBox(
              color: isDark ? const Color(0x8606070B) : const Color(0x64DCE3F2),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              math.max(14.0, safe.left + 8),
              math.max(10.0, safe.top + 6),
              math.max(14.0, safe.right + 8),
              math.max(10.0, safe.bottom + 6),
            ),
            child: Row(
              children: [
                // LEFT 37%: Permanent High-Contrast Glove-Friendly Driving Console
                Expanded(
                  flex: 37,
                  child: Container(
                    padding: EdgeInsets.all(compact ? 12 : 16),
                    decoration: BoxDecoration(
                      color: consoleBg,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: consoleBorder),
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const MeluneBrandMark(size: 28),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                context.tr('app.carName', '弥音车机'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: consolePrimary,
                                ),
                              ),
                            ),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.slider_horizontal_3,
                              size: 36,
                              iconSize: 16,
                              onArtwork: isDark,
                              onTap: () => showAudioEffectSheet(context),
                            ),
                            const SizedBox(width: 6),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.dot_radiowaves_left_right,
                              size: 36,
                              iconSize: 16,
                              onArtwork: isDark,
                              onTap: () => showMeluneConnectSheet(context),
                            ),
                            const SizedBox(width: 6),
                            MeluneAvatarOrb(
                              size: 36,
                              onTap: () => showAccountSettingsSheet(context),
                            ),
                          ],
                        ),
                        const Spacer(),
                        SizedBox.square(
                          dimension: artSize,
                          child: KeyedSubtree(
                            key: ValueKey('car_art_${song?.id ?? 'empty'}_$coverUrl'),
                            child: MeluneArtwork(
                              url: coverUrl,
                              size: artSize,
                              radius: compact ? 16 : 20,
                            ),
                          ),
                        ),
                        SizedBox(height: compact ? 8 : 12),
                        // Title + Artist Row with Favorite Heart cleanly above the scrubber
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    song?.title ?? context.tr('common.tapToPlay', '点击右侧歌单或漫游电台开播'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: compact ? 15 : 17.5,
                                      fontWeight: FontWeight.w800,
                                      color: consolePrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    song?.artist ?? 'MELUNE Car Cockpit',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: compact ? 12 : 13.5,
                                      color: consoleSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            AppleGlassCircleButton(
                              key: const ValueKey('car_favorite_btn_above_scrubber'),
                              icon: isFav
                                  ? CupertinoIcons.heart_fill
                                  : CupertinoIcons.heart,
                              size: compact ? 38 : 42,
                              iconSize: compact ? 18 : 20,
                              iconColor: isFav
                                  ? const Color(0xFFFF375F)
                                  : consolePrimary,
                              onArtwork: isDark,
                              onTap: () {
                                if (song != null) app.toggleFavorite(song);
                              },
                            ),
                          ],
                        ),
                        SizedBox(height: compact ? 8 : 11),
                        ValueListenableBuilder<int>(
                          valueListenable: app.positionMsNotifier,
                          builder: (_, posMs, _) {
                            final ratio =
                                durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;
                            return AppleScrubber(
                              ratio: ratio,
                              onChanged: (_) {},
                              onChangeEnd: (v) {
                                if (durMs > 0) app.seekTo((durMs * v).round());
                              },
                            );
                          },
                        ),
                        SizedBox(height: compact ? 8 : 12),
                        // Symmetrical 3-Button Glove-Friendly Driving Transport Triad
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.backward_fill,
                              size: btnSize,
                              iconSize: compact ? 19 : 23,
                              onArtwork: isDark,
                              onTap: app.previousTrack,
                            ),
                            AppleSpringTap(
                              onTap: app.togglePlay,
                              child: Container(
                                width: playBtnSize,
                                height: playBtnSize,
                                decoration: BoxDecoration(
                                  color: isDark ? Colors.white : const Color(0xFF0E1118),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  app.isPlaying
                                      ? CupertinoIcons.pause_fill
                                      : CupertinoIcons.play_fill,
                                  size: compact ? 24 : 29,
                                  color: isDark ? const Color(0xFF0E1016) : Colors.white,
                                ),
                              ),
                            ),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.forward_fill,
                              size: btnSize,
                              iconSize: compact ? 19 : 23,
                              onArtwork: isDark,
                              onTap: app.nextTrack,
                            ),
                          ],
                        ),
                        SizedBox(height: compact ? 8 : 12),
                        // Secondary Driving Controls: PlayMode Cycle + Volume -/+ Step
                        Row(
                          children: [
                            AppleGlassPillButton(
                              icon: _playModeIcon(app.playMode),
                              label: _playModeShortLabel(app.playMode),
                              height: compact ? 32 : 36,
                              horizontalPadding: 11,
                              fontSize: 12,
                              onArtwork: isDark,
                              onTap: app.cyclePlayMode,
                            ),
                            const Spacer(),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.volume_down,
                              size: compact ? 32 : 36,
                              iconSize: 15,
                              onArtwork: isDark,
                              onTap: () => _stepVolume(app, -0.1),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '${(app.desktopVolume * 100).round()}%',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: consoleSecondary,
                                ),
                              ),
                            ),
                            AppleGlassCircleButton(
                              icon: CupertinoIcons.volume_up,
                              size: compact ? 32 : 36,
                              iconSize: 15,
                              onArtwork: isDark,
                              onTap: () => _stepVolume(app, 0.1),
                            ),
                          ],
                        ),
                        const Spacer(),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 14),

                // RIGHT 63%: Quick Nav Pills + Spacious Driving Lyrics / Embedded Pages
                Expanded(
                  flex: 63,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            for (final item in [
                              (0, context.tr('nav.drivingLyrics', '驾驶歌词'), CupertinoIcons.quote_bubble_fill),
                              (1, context.tr('nav.home', '主页'), CupertinoIcons.house_fill),
                              (2, context.tr('nav.library', '资料库'), CupertinoIcons.music_albums_fill),
                              (3, context.tr('nav.radio', '漫游电台'), CupertinoIcons.dot_radiowaves_left_right),
                              (4, context.tr('nav.search', '搜索'), CupertinoIcons.search),
                            ]) ...[
                              AppleGlassPillButton(
                                icon: item.$3,
                                label: item.$2,
                                height: 42,
                                horizontalPadding: 16,
                                fontSize: 14,
                                onArtwork: _rightTab != item.$1 && isDark,
                                accentFill: _rightTab == item.$1,
                                onTap: () => setState(() => _rightTab = item.$1),
                              ),
                              const SizedBox(width: 10),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: MeluneDesktopContentScope(
                          inside: true,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: Container(
                              decoration: BoxDecoration(
                                color: stageBg,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: consoleBorder),
                              ),
                              child: switch (_rightTab) {
                                0 => Padding(
                                    padding: const EdgeInsets.only(left: 24, right: 12),
                                    child: KrcLyricsView(
                                      onSeekMs: (ms) => app.seekTo(ms),
                                      horizontalPadding: 8,
                                      bottomPadding: 40,
                                    ),
                                  ),
                                1 => HomePage(
                                    bottomInset: 24,
                                    compactEmbedded: true,
                                    onJumpToBrowse: () =>
                                        setState(() => _rightTab = 4),
                                  ),
                                2 => const LibraryPage(
                                    bottomInset: 24,
                                    compactEmbedded: true,
                                  ),
                                3 => const PersonalFmCenterPage(
                                    embedded: true,
                                    bottomInset: 24,
                                  ),
                                _ => SearchPage(
                                    bottomInset: 24,
                                    externalController: _searchCtrl,
                                    externalFocusNode: _searchFocus,
                                    submitNonce: _searchNonce,
                                    embeddedBottomBar: false,
                                    compactEmbedded: true,
                                  ),
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
