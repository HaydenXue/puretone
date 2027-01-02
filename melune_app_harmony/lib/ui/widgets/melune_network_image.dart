import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:melune_v3/services/storage/melune_image_cache.dart';
import 'package:melune_v3/services/storage/melune_debug_log.dart';

typedef MeluneImageLoadingBuilder = Widget Function(BuildContext context, String url);
typedef MeluneImageFailureBuilder = Widget Function(
  BuildContext context,
  String url,
  Object error,
);

/// `CachedNetworkImage` 的鸿蒙替身（参数名刻意保持一致，替换处不用改调用）。
///
/// 磁盘缓存走 [MeluneImageCache]（自己写文件，不依赖 sqflite），
/// 解码后的内存缓存由 Flutter 的 ImageCache 管，`memCacheWidth/Height` 仍然生效。
class MeluneNetworkImage extends StatefulWidget {
  const MeluneNetworkImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit,
    this.filterQuality,
    this.memCacheWidth,
    this.memCacheHeight,
    this.fadeInDuration = const Duration(milliseconds: 0),
    this.placeholder,
    this.errorWidget,
  });

  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final FilterQuality? filterQuality;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final Duration fadeInDuration;
  final MeluneImageLoadingBuilder? placeholder;
  final MeluneImageFailureBuilder? errorWidget;

  @override
  State<MeluneNetworkImage> createState() => _MeluneNetworkImageState();
}

class _MeluneNetworkImageState extends State<MeluneNetworkImage> {
  static const int _maxAttempts = 3;

  String? _path;
  Object? _error;
  int _attempt = 0;

  /// 磁盘缓存这条路彻底失败时，退到 Flutter 自带的网络图（不落盘、只进内存缓存）。
  /// 这样即使沙箱写入/解码在个别机器上出问题，封面也不会整站消失。
  bool _viaNetwork = false;
  bool _loggedPaint = false;

  @override
  void initState() {
    super.initState();
    meluneImageLog('[MELUNE v3] img init ${widget.imageUrl.hashCode} len=${widget.imageUrl.length}');
    // 同步路径表命中就直接画：这类图在真机上被高频重建，靠 await 会在
    // 「组件已 dispose」和「文件已就绪」之间反复错过，界面永远是占位图。
    _path = MeluneImageCache.cachedPath(widget.imageUrl);
    _load();
  }

  @override
  void dispose() {
    meluneImageLog('[MELUNE v3] img dispose ${widget.imageUrl.hashCode} path=${_path != null}');
    super.dispose();
  }

  @override
  void didUpdateWidget(MeluneNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _path = null;
      _error = null;
      _attempt = 0;
      _viaNetwork = false;
      _load();
    }
  }

  Future<void> _load() async {
    final url = widget.imageUrl;
    if (url.isEmpty) {
      setState(() => _error = StateError('empty url'));
      return;
    }
    try {
      final file = await MeluneImageCache.instance.fileFor(url);
      if (!mounted || url != widget.imageUrl) return;
      meluneImageLog('[MELUNE v3] img ok ${url.hashCode} ${file.path}');
      setState(() => _path = file.path);
    } catch (e) {
      if (!mounted || url != widget.imageUrl) return;
      // 一次性全网补封面的时候图片带宽会被抢，失败别直接钉死成占位图，
      // 退几次再看；退完还不行才落占位。
      if (_attempt < _maxAttempts) {
        _attempt++;
        final waitMs = 300 * _attempt * _attempt;
        await Future<void>.delayed(Duration(milliseconds: waitMs));
        if (!mounted || url != widget.imageUrl) return;
        unawaited(_load());
        return;
      }
      // 磁盘缓存彻底不通：改走内存直连，至少先让封面显示出来。
      meluneImageLog('[MELUNE v3] img give up ${url.hashCode} -> network');
      setState(() => _viaNetwork = true);
    }
  }

  Widget _fallback(Object error) {
    final builder = widget.errorWidget;
    if (builder != null) return builder(context, widget.imageUrl, error);
    return SizedBox(width: widget.width, height: widget.height);
  }

  /// 缓存的图解码不出来的自愈路径：删掉这张坏图、改走直连网络。
  ///
  /// 之前这里只 debugPrint 一句就落占位图 —— 沙箱里一旦躺着坏图（半截写入、
  /// 后缀对不上解码器），命中判定会一直把它当缓存返回，界面上就是"所有封面
  /// 一起消失"，重启也回不来。现在删图 + 退到 `Image.network` 先显示出来。
  void _onDecodeFail() {
    if (_viaNetwork) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(MeluneImageCache.instance.invalidate(widget.imageUrl));
      setState(() {
        _viaNetwork = true;
        _error = null;
        _path = null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) return _fallback(error);
    if (_viaNetwork) {
      return Image.network(
        widget.imageUrl,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        filterQuality: widget.filterQuality ?? FilterQuality.medium,
        cacheWidth: widget.memCacheWidth,
        cacheHeight: widget.memCacheHeight,
        errorBuilder: (_, e, _) => _fallback(e),
      );
    }
    final path = _path;
    if (path == null) {
      final builder = widget.placeholder;
      if (builder != null) return builder(context, widget.imageUrl);
      return SizedBox(width: widget.width, height: widget.height);
    }
    if (!_loggedPaint) {
      _loggedPaint = true;
      meluneImageLog('[MELUNE v3] img paint ${widget.imageUrl.hashCode} $path');
    }
    // 鸿蒙侧 `Image.file` 一旦带上 cacheWidth/cacheHeight，解码会走
    // resize 分支（ohos_image_generator 报 orientation:401 那种），
    // 解码失败就整站封面变占位图。这里不传尺寸，直接按原图解码，
    // 由 Flutter ImageCache 按 URL 复用，代价是多占一点内存。
    final image = Image.file(
      File(path),
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      filterQuality: widget.filterQuality ?? FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, e, _) {
        meluneImageLog('[MELUNE v3] img decode fail ${widget.imageUrl}: $e');
        _onDecodeFail();
        return _fallback(e);
      },
    );
    if (widget.fadeInDuration <= Duration.zero) return image;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: widget.fadeInDuration,
      curve: Curves.easeOut,
      builder: (_, v, child) => Opacity(opacity: v, child: child),
      child: image,
    );
  }
}
