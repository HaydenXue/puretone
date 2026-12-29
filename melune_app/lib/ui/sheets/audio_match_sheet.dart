import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/kugou/kugou_api.dart';
import 'package:melune_v3/services/native/native_bridges.dart';
import 'package:melune_v3/state/melune_app_state.dart';
import 'package:melune_v3/ui/apple/apple_glass_kit.dart';
import 'package:melune_v3/ui/apple/apple_icons.dart';
import 'package:melune_v3/ui/widgets/melune_widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Built-in Native Audio Recognition Sheet (`听歌识曲`):
/// - Captures 8kHz mono 16-bit PCM via native Android `AudioRecord`
/// - Animates liquid-glass acoustic rings driven by live microphone RMS amplitude
/// - Progressively probes KuGou `/fingerprint.service/v1/music_trackid_mulit` at 3.2s / 6.2s / 10s
Future<void> showAudioMatchSheet(BuildContext context) {
  final app = MeluneAppScope.of(context);
  return showSheet<void>(
    context: context,
    props: const SheetProps(detents: [0.68, 0.84]),
    builder: (ctx) => MeluneAppScope(
      state: app,
      child: const _AudioMatchSheet(),
    ),
  );
}

enum _MatchPhase { listening, probing, matched, empty, error }

class _AudioMatchSheet extends StatefulWidget {
  const _AudioMatchSheet();

  @override
  State<_AudioMatchSheet> createState() => _AudioMatchSheetState();
}

class _AudioMatchSheetState extends State<_AudioMatchSheet> {
  static const _thresholds = [3200, 6200, 10000];

  _MatchPhase _phase = _MatchPhase.listening;
  int _elapsedMs = 0;
  double _level = 0;
  String _errorText = '';
  List<AudioMatchResult> _results = const [];

  Timer? _pollTimer;
  int _sessionSeq = 0;
  bool _probingInFlight = false;
  final Set<int> _fired = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startSession());
  }

  @override
  void dispose() {
    _stopSession();
    super.dispose();
  }

  Future<void> _stopSession() async {
    _sessionSeq++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _probingInFlight = false;
    await MeluneNativeSystem.instance.stopAudioMatchCapture();
  }

  Future<void> _startSession() async {
    await _stopSession();
    if (!mounted) return;
    final seq = ++_sessionSeq;
    _fired.clear();
    setState(() {
      _phase = _MatchPhase.listening;
      _elapsedMs = 0;
      _level = 0;
      _errorText = '';
      _results = const [];
    });

    final app = MeluneAppScope.of(context);
    if (app.isPlaying) {
      unawaited(app.togglePlay());
    }

    final start = await MeluneNativeSystem.instance.startAudioMatchCapture(12000);
    if (!mounted || seq != _sessionSeq) return;
    if (!start.granted || !start.started) {
      setState(() {
        _phase = _MatchPhase.error;
        _errorText = start.error.isNotEmpty ? start.error : '未获取麦克风权限，请在系统设置开启麦克风权限';
      });
      return;
    }

    _pollTimer = Timer.periodic(const Duration(milliseconds: 120), (_) async {
      if (!mounted || seq != _sessionSeq) {
        _pollTimer?.cancel();
        return;
      }
      final snap = await MeluneNativeSystem.instance.getAudioMatchSnapshot(includePcm: false);
      if (!mounted || seq != _sessionSeq) return;
      setState(() {
        _elapsedMs = snap.durationMs;
        _level = snap.level;
      });

      for (final ms in _thresholds) {
        if (snap.durationMs >= ms && !_fired.contains(ms) && !_probingInFlight) {
          _fired.add(ms);
          final isFinal = ms == _thresholds.last;
          final full = await MeluneNativeSystem.instance.getAudioMatchSnapshot(includePcm: true);
          if (!mounted || seq != _sessionSeq) return;
          unawaited(_runProbe(full.pcmBase64, seq, isFinal));
          return;
        }
      }

      if (!snap.active && !_probingInFlight && _phase != _MatchPhase.matched) {
        if (!_fired.contains(10000)) {
          _fired.add(10000);
          final full = await MeluneNativeSystem.instance.getAudioMatchSnapshot(includePcm: true);
          if (mounted && seq == _sessionSeq) {
            unawaited(_runProbe(full.pcmBase64, seq, true));
          }
        } else {
          await _stopSession();
          if (mounted) setState(() => _phase = _MatchPhase.empty);
        }
      }
    });
  }

  Future<void> _runProbe(String b64, int seq, bool isFinal) async {
    if (_probingInFlight || seq != _sessionSeq) return;
    final bytes = b64.isNotEmpty ? base64Decode(b64) : null;
    if (bytes == null || bytes.length < 8000) {
      if (isFinal && mounted && seq == _sessionSeq) {
        await _stopSession();
        setState(() => _phase = _MatchPhase.empty);
      }
      return;
    }
    _probingInFlight = true;
    if (mounted && _phase == _MatchPhase.listening) {
      setState(() => _phase = _MatchPhase.probing);
    }
    try {
      final hits = await KugouApi.instance.matchAudioPcm(bytes);
      if (!mounted || seq != _sessionSeq) return;
      if (hits.isNotEmpty) {
        await _stopSession();
        MeluneNativeSystem.instance.haptic('medium');
        setState(() {
          _results = hits;
          _phase = _MatchPhase.matched;
        });
        return;
      }
      if (isFinal) {
        await _stopSession();
        if (mounted) setState(() => _phase = _MatchPhase.empty);
      } else if (mounted) {
        setState(() => _phase = _MatchPhase.listening);
      }
    } finally {
      _probingInFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = MeluneAppScope.of(context);
    final accent = ApplePalette.accent(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final ring1 = 1.0 + math.min(0.45, _level * 0.50);
    final ring2 = 1.18 + math.min(0.70, _level * 0.78);

    return AppleGlassSheetSurface(
      maxHeightFactor: 0.78,
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(20, 10, 20, bottomPad + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppleSheetGrabber(),
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  '听歌识曲',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: ApplePalette.label(context),
                  ),
                ),
                const Spacer(),
                AppleGlassCircleButton(
                  icon: CupertinoIcons.xmark,
                  size: 34,
                  iconSize: 15,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 20),

            if (_phase == _MatchPhase.listening || _phase == _MatchPhase.probing) ...[
              SizedBox(
                width: 196,
                height: 196,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedScale(
                      scale: ring2,
                      duration: const Duration(milliseconds: 140),
                      child: Container(
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accent.withValues(alpha: 0.12),
                        ),
                      ),
                    ),
                    AnimatedScale(
                      scale: ring1,
                      duration: const Duration(milliseconds: 110),
                      child: Container(
                        width: 102,
                        height: 102,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accent.withValues(alpha: 0.22),
                        ),
                      ),
                    ),
                    Container(
                      width: 82,
                      height: 82,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [accent, accent.withValues(alpha: 0.72)],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.40),
                            blurRadius: 24,
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        CupertinoIcons.waveform,
                        size: 36,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _phase == _MatchPhase.probing ? '正在匹配曲库声纹…' : '正在聆听周围旋律…',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ApplePalette.label(context),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '已采集 ${(_elapsedMs / 1000).toStringAsFixed(1)}s · 请尽量靠近音源播放',
                style: TextStyle(
                  fontSize: 12.5,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 18),
              AppleGlassPillButton(
                label: '停止聆听',
                height: 38,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ] else if (_phase == _MatchPhase.matched) ...[
              for (var i = 0; i < _results.length; i++) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ApplePalette.groupedCard(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: ApplePalette.cardBorder(context)),
                  ),
                  child: Row(
                    children: [
                      MeluneArtwork(url: _results[i].song.coverUrl, size: 54, radius: 12),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _results[i].song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: ApplePalette.label(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${_results[i].scorePct}%',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: accent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _results[i].song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: ApplePalette.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      AppleGlassCircleButton(
                        icon: app.isFavorite(_results[i].song)
                            ? CupertinoIcons.heart_fill
                            : CupertinoIcons.heart,
                        size: 36,
                        iconSize: 17,
                        iconColor: app.isFavorite(_results[i].song) ? accent : null,
                        onTap: () => app.toggleFavorite(_results[i].song),
                      ),
                      const SizedBox(width: 8),
                      AppleGlassCircleButton(
                        icon: CupertinoIcons.play_fill,
                        size: 36,
                        iconSize: 17,
                        iconColor: accent,
                        onTap: () {
                          app.playQueue(_results.map((r) => r.song).toList(), i);
                          Navigator.of(context).maybePop();
                        },
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              AppleGlassPillButton(
                icon: CupertinoIcons.refresh,
                label: '再识别一首',
                height: 40,
                onTap: _startSession,
              ),
            ] else ...[
              Icon(
                _phase == _MatchPhase.error
                    ? CupertinoIcons.mic_slash_fill
                    : CupertinoIcons.waveform,
                size: 46,
                color: ApplePalette.tertiaryLabel(context),
              ),
              const SizedBox(height: 12),
              Text(
                _phase == _MatchPhase.error ? _errorText : '未能识别到清晰旋律，请靠近音源重试',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  color: ApplePalette.secondaryLabel(context),
                ),
              ),
              const SizedBox(height: 18),
              AppleGlassPillButton(
                icon: CupertinoIcons.refresh,
                label: '重新识别',
                accentFill: true,
                height: 42,
                onTap: _startSession,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
