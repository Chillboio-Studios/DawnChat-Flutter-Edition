import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../core/image_cache.dart';

typedef NetImageError = Widget Function(
  BuildContext context,
  Object error,
  StackTrace? stack,
);

const _maxImageRetries = 3;
const _retryDelays = [
  Duration(milliseconds: 600),
  Duration(milliseconds: 1800),
  Duration(milliseconds: 4000),
];

/// Network image with a persistent disk cache, parallel downloads, and bounded
/// automatic retry on transient failures so icons/avatars do not sit blank.
class NetImage extends StatefulWidget {
  const NetImage(
    this.url, {
    super.key,
    this.width,
    this.height,
    this.fit,
    this.errorBuilder,
  });
  final String url;
  final double? width, height;
  final BoxFit? fit;
  final NetImageError? errorBuilder;

  @override
  State<NetImage> createState() => _NetImageState();
}

class _NetImageState extends State<NetImage> {
  int _attempt = 0;
  Timer? _retryTimer;

  @override
  void didUpdateWidget(covariant NetImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _attempt = 0;
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _scheduleRetry(int? cacheW, int? cacheH) {
    if (_attempt >= _maxImageRetries || _retryTimer != null) return;
    final delay = _retryDelays[_attempt];
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!mounted) return;
      // Evict both raw and resized providers from Flutter's image cache before
      // retrying so the next build triggers a fresh network request.
      final provider = netImageProvider(widget.url);
      PaintingBinding.instance.imageCache.evict(provider, includeLive: true);
      if (cacheW != null || cacheH != null) {
        final resized = ResizeImage.resizeIfNeeded(cacheW, cacheH, provider);
        PaintingBinding.instance.imageCache.evict(resized, includeLive: true);
      }
      if (useDiskImageCache) {
        imageCacheManager.removeFile(widget.url).catchError((_) {});
      }
      setState(() => _attempt++);
    });
  }

  Widget _onError(
    BuildContext context,
    Object error,
    StackTrace? stack, {
    int? cacheW,
    int? cacheH,
  }) {
    if (_attempt < _maxImageRetries) {
      _scheduleRetry(cacheW, cacheH);
    }
    return widget.errorBuilder?.call(context, error, stack) ??
        SizedBox(width: widget.width, height: widget.height);
  }

  @override
  Widget build(BuildContext context) {
    // Blank URLs have no image — same guard as the Android RemoteImage fix.
    if (widget.url.isEmpty) {
      return widget.errorBuilder?.call(context, '', null) ??
          SizedBox(width: widget.width, height: widget.height);
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final w = widget.width != null && widget.width!.isFinite
        ? widget.width
        : null;
    final h = widget.height != null && widget.height!.isFinite
        ? widget.height
        : null;

    if (!useDiskImageCache) {
      final cacheW = w != null ? (w * dpr).ceil() : null;
      final cacheH = h != null ? (h * dpr).ceil() : null;
      return Image.network(
        widget.url,
        key: ValueKey('${widget.url}#$_attempt'),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (c, e, s) =>
            _onError(c, e, s, cacheW: cacheW, cacheH: cacheH),
      );
    }
    final scale = dpr < 2.0 ? 2.0 : dpr;
    final targetW = w == null ? null : (w * scale).ceil();
    final targetH = h == null ? null : (h * scale).ceil();
    final memW = targetW != null && targetW < 256 ? 256 : targetW;
    final memH = targetH != null && targetH < 256 ? 256 : targetH;
    return CachedNetworkImage(
      key: ValueKey('${widget.url}#$_attempt'),
      imageUrl: widget.url,
      cacheManager: imageCacheManager,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      filterQuality: FilterQuality.medium,
      memCacheWidth: memW,
      memCacheHeight: memH,
      fadeInDuration: const Duration(milliseconds: 100),
      fadeOutDuration: Duration.zero,
      errorWidget: (c, u, e) => _onError(c, e, null, cacheW: memW, cacheH: memH),
    );
  }
}

ImageProvider netImageProvider(String url) => url.isEmpty
    ? MemoryImage(Uint8List(0))
    : !useDiskImageCache
    ? NetworkImage(url)
    : CachedNetworkImageProvider(url, cacheManager: imageCacheManager);

/// Network SVG backed by the same cache with bounded automatic retry.
class NetSvg extends StatefulWidget {
  const NetSvg(
    this.url, {
    super.key,
    this.width,
    this.height,
    this.placeholderBuilder,
    this.errorBuilder,
  });
  final String url;
  final double? width, height;
  final WidgetBuilder? placeholderBuilder;
  final NetImageError? errorBuilder;

  @override
  State<NetSvg> createState() => _NetSvgState();
}

class _NetSvgState extends State<NetSvg> {
  int _attempt = 0;
  Timer? _retryTimer;
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.url.isEmpty
        ? Future.error('Empty URL')
        : cachedBytes(widget.url);
  }

  @override
  void didUpdateWidget(covariant NetSvg oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _attempt = 0;
      _future = widget.url.isEmpty
          ? Future.error('Empty URL')
          : cachedBytes(widget.url);
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _scheduleRetry() {
    if (_attempt >= _maxImageRetries || _retryTimer != null) return;
    final delay = _retryDelays[_attempt];
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      if (!mounted) return;
      evictFailedCachedBytes(widget.url);
      setState(() {
        _attempt++;
        _future = cachedBytes(widget.url);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url.isEmpty) {
      return widget.errorBuilder?.call(context, 'Empty URL', null) ??
          const SizedBox.shrink();
    }
    return FutureBuilder<Uint8List>(
      key: ValueKey('${widget.url}#$_attempt'),
      future: _future,
      builder: (c, snap) {
        if (snap.hasData) {
          return SvgPicture.memory(
            snap.data!,
            width: widget.width,
            height: widget.height,
            errorBuilder: widget.errorBuilder,
          );
        }
        if (snap.hasError) {
          // This widget's own fetch failed, but another widget may have since
          // fetched the same URL successfully — adopt the recovered bytes
          // rather than sticking on the fallback until remount.
          final recovered = peekCachedBytes(widget.url);
          if (recovered != null) {
            _future = Future.value(recovered);
            return SvgPicture.memory(
              recovered,
              width: widget.width,
              height: widget.height,
              errorBuilder: widget.errorBuilder,
            );
          }
          if (_attempt < _maxImageRetries) {
            _scheduleRetry();
          }
          return widget.errorBuilder?.call(c, snap.error!, snap.stackTrace) ??
              const SizedBox.shrink();
        }
        return widget.placeholderBuilder?.call(c) ??
            SizedBox(width: widget.width, height: widget.height);
      },
    );
  }
}
