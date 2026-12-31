import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:melune_v3/state/melune_app_state.dart';

/// Real Impeller GLSL silk album-art fluid background driven by `shaders/melune_fluid.frag`.
/// Smoothly cross-fades the 4 album palette colors on track switch and pauses automatically when idle.
class MeluneFluidBackdrop extends StatefulWidget {
  const MeluneFluidBackdrop({
    super.key,
    required this.colors,
    required this.animate,
  });

  final List<Color> colors;
  final bool animate;

  /// Pre-compiles `shaders/melune_fluid.frag` in the background on desktop startup so
  /// expanding PC fullscreen stage NEVER stalls Windows ANGLE/Skia rasterization (0ms open!).
  static Future<void> prewarm() async {
    if (_MeluneFluidBackdropState._cachedProgram != null) return;
    try {
      _MeluneFluidBackdropState._cachedProgram =
          await ui.FragmentProgram.fromAsset('shaders/melune_fluid.frag');
    } catch (_) {
      // Headless widget tests gracefully stay on gradient fallback
    }
  }

  @override
  State<MeluneFluidBackdrop> createState() => _MeluneFluidBackdropState();
}

class _MeluneFluidBackdropState extends State<MeluneFluidBackdrop>
    with SingleTickerProviderStateMixin {
  static ui.FragmentProgram? _cachedProgram;
  ui.FragmentProgram? _program;
  ui.FragmentShader? _persistentShader;
  late final Ticker _ticker;
  double _time = 0;
  Duration _lastElapsed = Duration.zero;
  Duration _lastPaintElapsed = Duration.zero;
  late List<Color> _currentColors;
  bool _tickerEnabled = true;
  int _frameIntervalMs = 32;

  @override
  void initState() {
    super.initState();
    _currentColors = _pad4(widget.colors);
    _ticker = createTicker(_onTick);
    _loadShader();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    final sz = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final physicalPixels = sz.width * sz.height * dpr * dpr;
    // On high-res 2.5K/3K tablets & desktops (>2.2M px), silky 24fps (42ms) halves GPU load!
    _frameIntervalMs = physicalPixels > 2200000 ? 42 : 32;
    _syncTicker();
  }

  void _syncTicker() {
    final shouldRun = widget.animate && _tickerEnabled;
    if (shouldRun && !_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
    }
  }

  List<Color> _pad4(List<Color> src) {
    final fallback = const [
      Color(0xFF4C7FFF),
      Color(0xFF38BDF8),
      Color(0xFF6366F1),
      Color(0xFF1E3A8A),
    ];
    return List<Color>.generate(
      4,
      (i) => i < src.length ? src[i] : fallback[i],
    );
  }

  Future<void> _loadShader() async {
    if (_cachedProgram != null) {
      if (mounted) {
        _persistentShader?.dispose();
        _persistentShader = _cachedProgram!.fragmentShader();
        setState(() => _program = _cachedProgram);
      }
      return;
    }
    try {
      final p = await ui.FragmentProgram.fromAsset('shaders/melune_fluid.frag');
      _cachedProgram = p;
      if (mounted) {
        _persistentShader?.dispose();
        _persistentShader = p.fragmentShader();
        setState(() => _program = p);
      }
    } catch (_) {
      // Fallback gracefully in headless widget test environment
    }
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastElapsed).inMicroseconds / 1e6;
    _lastElapsed = elapsed;
    if (dt > 0 && dt < 0.25) {
      _time += dt;
    }
    final target = _pad4(widget.colors);
    var changed = false;
    for (var i = 0; i < 4; i++) {
      final next = Color.lerp(_currentColors[i], target[i], (dt * 2.4).clamp(0.02, 0.25))!;
      if (next != _currentColors[i]) {
        _currentColors[i] = next;
        changed = true;
      }
    }
    final sincePaintMs = (elapsed - _lastPaintElapsed).inMilliseconds;
    if (changed || (widget.animate && sincePaintMs >= _frameIntervalMs)) {
      _lastPaintElapsed = elapsed;
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant MeluneFluidBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _persistentShader?.dispose();
    _persistentShader = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lowGpu = MeluneAppScope.maybeOf(context)?.lowEndGpuGuard == true;
    final shader = lowGpu ? null : _persistentShader;
    if (shader == null || _program == null) {
      // Strictly 100% opaque dark layered backdrop in low-GPU mode (Fixes #137 transparent bleed-through!)
      final topTint = Color.alphaBlend(
        _currentColors[0].withValues(alpha: 0.62),
        const Color(0xFF0A0D18),
      );
      final botTint = Color.alphaBlend(
        _currentColors[2].withValues(alpha: 0.54),
        const Color(0xFF080A12),
      );
      return RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFF0A0D18),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                topTint,
                const Color(0xFF0A0D18),
                botTint,
              ],
            ),
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: _FluidShaderPainter(
          shader: shader,
          time: _time,
          colors: _currentColors,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _FluidShaderPainter extends CustomPainter {
  const _FluidShaderPainter({
    required this.shader,
    required this.time,
    required this.colors,
  });

  final ui.FragmentShader shader;
  final double time;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, time);
    var idx = 3;
    for (var i = 0; i < 4; i++) {
      final c = colors[i];
      shader.setFloat(idx++, c.r);
      shader.setFloat(idx++, c.g);
      shader.setFloat(idx++, c.b);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _FluidShaderPainter oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.time != time ||
      oldDelegate.colors != colors;
}
