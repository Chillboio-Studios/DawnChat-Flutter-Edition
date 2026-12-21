import 'package:media_kit/media_kit.dart';

bool _mediaKitInitialized = false;

/// Lazily initializes `media_kit` on first media playback instead of blocking
/// cold startup with native `libmpv` dynamic library loading.
void ensureMediaKitInitialized() {
  if (_mediaKitInitialized) return;
  _mediaKitInitialized = true;
  MediaKit.ensureInitialized();
}
