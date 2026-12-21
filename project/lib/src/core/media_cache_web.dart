import 'dart:js_interop';

import 'package:web/web.dart' as web;

const _maxBlobEntries = 64;
final Map<String, String> _blobUrls = {};
final Map<String, Future<String>> _inFlight = {};

/// Fetches [url] once into a browser `Blob` object URL so looping media (e.g.
/// GIFs played via `media_kit`) loops from local browser memory instead of
/// re-downloading on every repeat. Falls back to [url] on fetch/CORS error.
Future<String> cachedMediaSource(String url) {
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
      while (_blobUrls.length > _maxBlobEntries) {
        final oldestKey = _blobUrls.keys.first;
        final oldestUrl = _blobUrls.remove(oldestKey);
        if (oldestUrl != null) web.URL.revokeObjectURL(oldestUrl);
      }
      return blobUrl;
    } catch (_) {
      return url;
    } finally {
      _inFlight.remove(url);
    }
  }();
}
