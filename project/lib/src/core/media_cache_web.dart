import 'dart:js_interop';

import 'package:web/web.dart' as web;

const _maxBlobEntries = 64;
final Map<String, String> _blobUrls = {};
final Map<String, int> _activeRefs = {};
final Map<String, Future<String>> _inFlight = {};

void _evictIdleBlobs() {
  if (_blobUrls.length <= _maxBlobEntries) return;
  final keys = _blobUrls.keys.toList();
  for (final k in keys) {
    if (_blobUrls.length <= _maxBlobEntries) break;
    if ((_activeRefs[k] ?? 0) > 0) continue;
    final evicted = _blobUrls.remove(k);
    if (evicted != null) web.URL.revokeObjectURL(evicted);
  }
}

/// Fetches [url] once into a browser `Blob` object URL so looping media (e.g.
/// GIFs played via `media_kit`) loops from local browser memory instead of
/// re-downloading on every repeat. Callers must pair each call with
/// [releaseCachedMediaSource] on dispose so active players are never evicted.
/// Falls back to [url] on fetch/CORS error.
Future<String> cachedMediaSource(String url) {
  _activeRefs[url] = (_activeRefs[url] ?? 0) + 1;
  final existing = _blobUrls.remove(url);
  if (existing != null) {
    _blobUrls[url] = existing;
    return Future.value(existing);
  }
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return Future.value(url);
  }
  return _inFlight[url] ??= () async {
    try {
      final response = await web.window.fetch(url.toJS).toDart;
      if (!response.ok) return url;
      final blob = await response.blob().toDart;
      final blobUrl = web.URL.createObjectURL(blob);
      _blobUrls[url] = blobUrl;
      _evictIdleBlobs();
      return blobUrl;
    } catch (_) {
      return url;
    } finally {
      _inFlight.remove(url);
    }
  }();
}

/// Releases one active reference to [url] and evicts idle cached blobs if over
/// budget.
void releaseCachedMediaSource(String url) {
  final count = (_activeRefs[url] ?? 0) - 1;
  if (count <= 0) {
    _activeRefs.remove(url);
  } else {
    _activeRefs[url] = count;
  }
  _evictIdleBlobs();
}
