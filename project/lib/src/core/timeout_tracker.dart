import 'dart:async';

/// Tracks whether an RFC3339 timeout is currently active, scheduling a single
/// wake-up exactly when it expires instead of polling a clock.
class TimeoutTracker {
  TimeoutTracker(this._onExpiry);

  final void Function() _onExpiry;
  Timer? _timer;
  String? _watched;

  bool isActive(Object? timeout) {
    final value = timeout is String ? timeout : null;
    if (value != _watched) {
      _watched = value;
      _timer?.cancel();
      _timer = null;
    }

    final expiry = value == null ? null : DateTime.tryParse(value);
    final active = expiry?.isAfter(DateTime.now()) ?? false;
    if (!active) {
      _timer?.cancel();
      _timer = null;
      return false;
    }

    _timer ??= Timer(expiry!.difference(DateTime.now()), () {
      _timer = null;
      _onExpiry();
    });
    return true;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Tracks the earliest expiry in a changing set, waking once so the owner can
/// re-evaluate all of its expiring values and feed the tracker again.
class ExpiryTracker {
  ExpiryTracker(this._onExpiry);

  final void Function() _onExpiry;
  Timer? _timer;
  DateTime? _watched;

  void sync(Iterable<DateTime> expiries) {
    final now = DateTime.now();
    DateTime? earliest;
    for (final expiry in expiries) {
      if (!expiry.isAfter(now)) {
        continue;
      }
      if (earliest == null || expiry.isBefore(earliest)) {
        earliest = expiry;
      }
    }

    if (earliest == _watched && _timer != null) {
      return;
    }
    _watched = earliest;
    _timer?.cancel();
    _timer = null;
    if (earliest == null) {
      return;
    }
    _timer = Timer(earliest.difference(now), () {
      _timer = null;
      _watched = null;
      _onExpiry();
    });
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _watched = null;
  }
}
