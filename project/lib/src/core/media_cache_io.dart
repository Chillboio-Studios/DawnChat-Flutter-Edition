import 'image_cache.dart';

final Map<String, Future<String>> _inFlight = {};

/// Downloads [url] once into the persistent disk cache and returns its local
/// file path so looping media (e.g. GIFs played via `media_kit`) never
/// re-downloads on every loop iteration. Falls back to [url] on error.
Future<String> cachedMediaSource(String url) {
  if (!useDiskImageCache) return Future.value(url);
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return Future.value(url);
  }
  return _inFlight[url] ??= () async {
    try {
      final file = await imageCacheManager.getSingleFile(url);
      return file.path;
    } catch (_) {
      return url;
    } finally {
      _inFlight.remove(url);
    }
  }();
}

/// Releases a previously acquired media source (no-op on native disk cache).
void releaseCachedMediaSource(String url) {}
