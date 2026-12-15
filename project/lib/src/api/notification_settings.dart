import '../core/json.dart';

final _timestampZone = RegExp(r'(?:Z|[+-]\d{2}:?\d{2})$', caseSensitive: false);

/// Parses the backend timestamp as RFC3339. Appwrite datetime columns can
/// round-trip values without their original zone suffix; those values are
/// stored in UTC, so a missing zone is treated as UTC rather than local time.
DateTime? parseNotificationTimestamp(String raw) {
  final value = raw.trim();
  if (value.isEmpty) {
    return null;
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null) {
    return null;
  }
  final hasZone = _timestampZone.hasMatch(value);
  if (hasZone) {
    return parsed;
  }
  final iso = value.contains('T') ? value : value.replaceFirst(' ', 'T');
  return DateTime.tryParse('${iso}Z') ?? parsed;
}

class NotificationSetting {
  const NotificationSetting({required this.preference, this.mutedUntil});

  static const allMessages = 'AllMessages';
  static const mentions = 'Mentions';
  static const none = 'None';

  final String preference;
  final String? mutedUntil;

  static bool validPreference(Object? value) =>
      value == allMessages || value == mentions || value == none;

  DateTime? get muteExpiry {
    final raw = mutedUntil;
    if (raw == null || raw.isEmpty) {
      return null;
    }
    return parseNotificationTimestamp(raw);
  }

  bool muteActive([DateTime? now]) {
    final expiry = muteExpiry;
    return expiry != null && expiry.isAfter(now ?? DateTime.now());
  }

  NotificationSetting withoutMute() =>
      NotificationSetting(preference: preference);

  @override
  bool operator ==(Object other) =>
      other is NotificationSetting &&
      other.preference == preference &&
      other.mutedUntil == mutedUntil;

  @override
  int get hashCode => Object.hash(preference, mutedUntil);
}

class NotificationSettingsState {
  final Map<String, NotificationSetting> channels = {};
  final Map<String, NotificationSetting> servers = {};

  static String? _id(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  static NotificationSetting? _normalise(
    Object? preference,
    Object? mutedUntil,
    DateTime now,
  ) {
    if (!NotificationSetting.validPreference(preference)) {
      return null;
    }

    String? mute;
    if (mutedUntil is String && mutedUntil.isNotEmpty) {
      final expiry = parseNotificationTimestamp(mutedUntil);
      if (expiry != null && expiry.isAfter(now)) {
        // Canonicalise equivalent RFC3339 spellings so a gateway echo and a
        // later Ready hydration compare equal instead of flickering the row.
        mute = expiry.toUtc().toIso8601String();
      }
    }
    if (mute == null && preference == NotificationSetting.mentions) {
      return null;
    }
    return NotificationSetting(
      preference: preference as String,
      mutedUntil: mute,
    );
  }

  void clear() {
    channels.clear();
    servers.clear();
  }

  NotificationSetting? forTarget(String kind, String id) =>
      kind == 'channel' ? channels[id] : servers[id];

  bool setEntry(String kind, String id, NotificationSetting? setting) {
    final map = kind == 'channel' ? channels : servers;
    final previous = map[id];
    if (setting == null) {
      if (!map.containsKey(id)) {
        return false;
      }
      map.remove(id);
      return true;
    }
    if (previous == setting) {
      return false;
    }
    map[id] = setting;
    return true;
  }

  bool setTarget(
    String kind,
    String id,
    String preference,
    String? mutedUntil, {
    DateTime? now,
  }) {
    final setting = _normalise(preference, mutedUntil, now ?? DateTime.now());
    return setEntry(kind, id, setting);
  }

  void hydrate(Object? entries, {DateTime? now}) {
    clear();
    final at = now ?? DateTime.now();
    if (entries is! List) {
      return;
    }
    for (final raw in entries) {
      if (raw is! Map) {
        continue;
      }
      final entry = raw.cast<String, dynamic>();
      final channel = _id(entry['channel']);
      final server = _id(entry['server']);
      final setting = _normalise(entry['preference'], entry['muted_until'], at);
      if (setting == null) {
        continue;
      }
      if (channel != null) {
        channels[channel] = setting;
      } else if (server != null) {
        servers[server] = setting;
      }
    }
  }

  bool applyUpdate(Json event, {DateTime? now}) {
    final channel = _id(event['channel']);
    final server = _id(event['server']);
    final kind = channel != null ? 'channel' : 'server';
    final id = channel ?? server;
    if (id == null) {
      return false;
    }
    final setting = _normalise(
      event['preference'],
      event['muted_until'],
      now ?? DateTime.now(),
    );
    return setEntry(kind, id, setting);
  }

  /// Sweeps expired mutes and returns the affected `(kind, id)` targets.
  /// Pure mute-carrier rows (Mentions with no remaining mute) disappear;
  /// explicit AllMessages/None rows lose only their mute component.
  List<(String, String)> sweepExpiredTargets([DateTime? now]) {
    final at = now ?? DateTime.now();
    final affected = <(String, String)>[];
    for (final (kind, map) in [('channel', channels), ('server', servers)]) {
      for (final entry in map.entries.toList()) {
        final setting = entry.value;
        final expiry = setting.muteExpiry;
        final expired =
            setting.mutedUntil != null &&
            (expiry == null || !expiry.isAfter(at));
        if (!expired) {
          continue;
        }
        if (setting.preference == NotificationSetting.mentions) {
          map.remove(entry.key);
        } else {
          map[entry.key] = setting.withoutMute();
        }
        affected.add((kind, entry.key));
      }
    }
    return affected;
  }

  bool sweepExpired([DateTime? now]) => sweepExpiredTargets(now).isNotEmpty;

  Iterable<DateTime> activeMuteExpiries([DateTime? now]) sync* {
    final at = now ?? DateTime.now();
    for (final map in [channels, servers]) {
      for (final setting in map.values) {
        final expiry = setting.muteExpiry;
        if (expiry != null && expiry.isAfter(at)) {
          yield expiry;
        }
      }
    }
  }
}
