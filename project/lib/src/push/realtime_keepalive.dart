import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Owns the Android foreground service that keeps the realtime websocket
/// alive while the app is backgrounded.
///
/// Without it, Android suspends the process within seconds of backgrounding
/// (aggressive OEM builds sooner, sometimes even while the app is foreground
/// but throttled), blackholing every realtime event until the next launch.
/// The service itself does no work — the socket lives in the main isolate —
/// it exists purely so the OS keeps the process running. Costs the mandatory
/// silent persistent notification; users who dislike it can turn the feature
/// off in notification settings.
///
/// No-op on every platform except Android: iOS forbids general background
/// networking, desktop OSes do not suspend app networking, and browsers
/// control tab lifecycles themselves.
class RealtimeKeepalive {
  RealtimeKeepalive._();
  static final RealtimeKeepalive instance = RealtimeKeepalive._();

  static const _channel = MethodChannel('dawnchat/realtime_service');
  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool _active = false;

  /// Idempotently drives the service towards [wanted]. Failures are
  /// deliberately silent — a missing or rejected service must never break
  /// the app; the reconnect-and-backfill path remains correct without it.
  void sync(bool wanted) {
    final target = wanted && _supported;
    if (target == _active) return;
    _active = target;
    unawaited(
      _channel
          .invokeMethod<void>(target ? 'start' : 'stop')
          .catchError((Object _) => null),
    );
  }
}
