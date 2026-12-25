import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import 'account_storage.dart';

export 'account_storage.dart';

const interfaceFonts = <String>[
  'Atkinson Hyperlegible',
  'Bitter',
  'Comic Neue',
  'IBM Plex Sans',
  'Inter',
  'Lato',
  'Lexend',
  'Montserrat',
  'Noto Sans',
  'Open Sans',
  'OpenDyslexic',
  'Plus Jakarta Sans',
  'Poppins',
  'Raleway',
  'Roboto',
  'Ubuntu',
];

const monospaceFonts = <String>[
  'Fira Code',
  'IBM Plex Mono',
  'JetBrains Mono',
  'Roboto Mono',
  'Source Code Pro',
  'Space Mono',
  'Ubuntu Mono',
];

const m3Variants = <String>[
  'monochrome',
  'neutral',
  'tonal_spot',
  'vibrant',
  'expressive',
  'fidelity',
  'content',
  'rainbow',
  'fruit_salad',
];

const unicodeEmojiPacks = <String>[
  'fluent-3d',
  'fluent-color',
  'fluent-flat',
  'mutant',
  'noto',
  'twemoji',
];

const soundKeys = <String>[
  'message',
  'mute',
  'unmute',
  'deafen',
  'undeafen',
  'userJoinVoice',
  'userLeaveVoice',
  'userMoved',
  'streamStart',
  'streamEnd',
  'streamViewerJoin',
  'streamViewerLeave',
  'ringtoneIncoming',
  'ringtoneOutgoing',
];

/// Persistent client settings; keys and defaults mirror the web client's state stores.
///
/// Device-global values live in one JSON document. Account-local values are
/// loaded for [accountScope] only and are persisted below the physical prefix
/// documented in [AccountStorageKeys]. Switching scope replaces the in-memory
/// account map wholesale, so missing keys fall back to defaults instead of
/// leaking values from the previous account.
class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs) {
    final raw = _prefs.getString(AccountStorageKeys.globalStateKey);
    if (raw != null) {
      try {
        _globalData.addAll(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {}
    }
    // Migrate show_send_button to the accessibility key category (web #579).
    const legacy = 'settings.appearance:show_send_button';
    const migrated = 'settings.accessibility:show_send_button';
    if (_globalData.containsKey(legacy)) {
      if (!_globalData.containsKey(migrated) && _globalData[legacy] is bool) {
        _globalData[migrated] = _globalData[legacy];
      }
      _globalData.remove(legacy);
      _globalDirtyOnLoad = true;
    }
  }

  static const _storageVersionKey = 'storage.migrationVersion';
  static const _currentStorageVersion = 1;

  final SharedPreferences _prefs;
  final Map<String, dynamic> _globalData = {};
  Map<String, dynamic> _accountData = {};
  AccountScope? _accountScope;
  final Map<String, Future<void>> _writeChains = {};
  bool _globalDirtyOnLoad = false;
  bool _globalPersistScheduled = false;

  /// Account whose local keys are currently exposed through `raw`/`_get`.
  AccountScope? get accountScope => _accountScope;

  static Future<SettingsStore> load() async {
    final store = SettingsStore(await SharedPreferences.getInstance());
    await store._migrateAccountStorage();
    return store;
  }

  T _get<T>(String key, T fallback) {
    final v = AccountStorageKeys.isAccountScopedKey(key)
        ? _accountData[key]
        : _globalData[key];
    return v is T ? v : fallback;
  }

  void _set(String key, Object? value) {
    if (AccountStorageKeys.isAccountScopedKey(key)) {
      if (value == null) {
        _accountData.remove(key);
      } else {
        _accountData[key] = value;
      }
      final scope = _accountScope;
      if (scope != null) _writeAccountValue(scope, key, value);
    } else {
      if (value == null) {
        _globalData.remove(key);
      } else {
        _globalData[key] = value;
      }
      _persistGlobal();
    }
    notifyListeners();
  }

  /// Serialises writes per physical key. The value is JSON-encoded before it
  /// is queued, so mutating account state or switching scope cannot make a
  /// late write spill into the wrong account (the upstream localforage race).
  Future<void> _enqueueWrite(String key, Future<bool> Function() action) {
    final previous = _writeChains[key] ?? Future<void>.value();
    final operation = previous.then((_) => action()).then((_) {});
    _writeChains[key] = operation;
    unawaited(
      operation.then((_) {}, onError: (_) {}).whenComplete(() {
        if (identical(_writeChains[key], operation)) _writeChains.remove(key);
      }),
    );
    return operation;
  }

  /// Coalesces multiple synchronous writes to [_globalData] in the same event
  /// turn into a single JSON encode + SharedPreferences write, without adding
  /// any timers.
  void _persistGlobal() {
    if (_globalPersistScheduled) return;
    _globalPersistScheduled = true;
    scheduleMicrotask(_flushGlobalNow);
  }

  void _flushGlobalNow() {
    if (!_globalPersistScheduled) return;
    _globalPersistScheduled = false;
    final encoded = jsonEncode(_globalData);
    _enqueueWrite(
      AccountStorageKeys.globalStateKey,
      () => _prefs.setString(AccountStorageKeys.globalStateKey, encoded),
    );
  }

  Future<void> _writeAccountValue(
    AccountScope scope,
    String logicalKey,
    Object? value,
  ) {
    final physical = AccountStorageKeys.keyFor(scope, logicalKey);
    final encoded = value == null ? null : jsonEncode(value);
    return _enqueueWrite(
      physical,
      () => encoded == null
          ? _prefs.remove(physical)
          : _prefs.setString(physical, encoded),
    );
  }

  /// Waits until every currently queued write has been durably handed to
  /// SharedPreferences. ClientStore calls this before changing account scope.
  Future<void> flushStorage() async {
    _flushGlobalNow();
    while (_writeChains.isNotEmpty) {
      await Future.wait(
        _writeChains.values.toList(growable: false),
        eagerError: false,
      );
      _flushGlobalNow();
    }
  }

  Map<String, dynamic> _readAccountData(AccountScope scope) {
    final prefix = AccountStorageKeys.prefixFor(scope);
    final out = <String, dynamic>{};
    for (final physical in _prefs.getKeys()) {
      if (!physical.startsWith(prefix)) continue;
      final parsed = AccountStorageKeys.parse(physical);
      if (parsed == null || parsed.$1 != scope) continue;
      final raw = _prefs.getString(physical);
      if (raw == null) continue;
      try {
        out[parsed.$2] = jsonDecode(raw);
      } catch (_) {}
    }
    return out;
  }

  void _openAccountScope(
    AccountScope? scope, {
    bool notify = true,
    bool force = false,
  }) {
    if (scope == _accountScope && !force) return;
    _accountScope = scope;
    _accountData = scope == null ? {} : _readAccountData(scope);
    // Dirty cross-device-sync keys are runtime state, but they still belong
    // to the account that produced them. Keep one queue per scope so a slow
    // upload for A can neither be exported from nor requeued into B after a
    // rapid A→B→A switch.
    _syncQueue = _syncQueuesByScope.putIfAbsent(
      _syncQueueScopeKey(scope),
      () => <String>{},
    );
    if (notify) notifyListeners();
  }

  /// Loads another account's local values. This is synchronous because the
  /// SharedPreferences instance is already initialised; writes remain queued
  /// and scoped by physical key.
  void openAccountScope(AccountScope? scope) => _openAccountScope(scope);

  /// Reads a value for an inactive account without changing the active scope.
  T? accountValueFor<T>(AccountScope scope, String logicalKey) {
    if (scope == _accountScope) return raw<T>(logicalKey);
    final encoded = _prefs.getString(
      AccountStorageKeys.keyFor(scope, logicalKey),
    );
    if (encoded == null) return null;
    try {
      final value = jsonDecode(encoded);
      return value is T ? value : null;
    } catch (_) {
      return null;
    }
  }

  /// Writes a value for an inactive account without changing active scope.
  Future<void> setAccountValueFor(
    AccountScope scope,
    String logicalKey,
    Object? value,
  ) async {
    if (!AccountStorageKeys.isAccountScopedKey(logicalKey)) {
      throw ArgumentError('$logicalKey is not an account-scoped key');
    }
    if (scope == _accountScope) {
      _set(logicalKey, value);
    } else {
      await _writeAccountValue(scope, logicalKey, value);
    }
  }

  // ----- multi-session auth index -----

  List<AccountSession> _sessions() {
    final raw = _globalData['auth.sessions'];
    if (raw is! List) return [];
    return [
      for (final item in raw)
        if (item is Map) AccountSession.fromJson(item.cast<String, dynamic>()),
    ].where((s) => s.userId.isNotEmpty && s.token.isNotEmpty).toList();
  }

  Map<String, String> _activeSessions() {
    final raw = _globalData['auth.active'];
    if (raw is! Map) return {};
    return {
      for (final entry in raw.entries)
        if (entry.key is String && entry.value is String)
          entry.key as String: entry.value as String,
    };
  }

  void _writeAuthIndex(
    List<AccountSession> sessions,
    Map<String, String> active,
  ) {
    _globalData['auth.sessions'] = [for (final s in sessions) s.toJson()];
    _globalData['auth.active'] = active;
    _persistGlobal();
  }

  /// All remembered sessions, active or inactive, across every instance.
  List<AccountSession> get accountSessions => List.unmodifiable(_sessions());

  List<AccountSession> sessionsFor(String? host) {
    final key = AccountStorageKeys.hostKey(host);
    return List.unmodifiable(_sessions().where((s) => s.hostKey == key));
  }

  AccountSession? sessionFor(String? host, String userId) {
    final key = AccountStorageKeys.hostKey(host);
    for (final session in _sessions()) {
      if (session.hostKey == key && session.userId == userId) return session;
    }
    return null;
  }

  AccountSession? activeSessionFor(String? host) {
    final key = AccountStorageKeys.hostKey(host);
    final userId = _activeSessions()[key];
    return userId == null ? null : sessionFor(host, userId);
  }

  List<AccountSession> inactiveSessionsFor(String? host) {
    final active = activeSessionFor(host);
    return List.unmodifiable(sessionsFor(host).where((s) => s != active));
  }

  bool hasInactiveSessions(String? host) =>
      inactiveSessionsFor(host).isNotEmpty;

  /// Cross-account impersonation marker: `hostKey|impersonatedUserId|
  /// adminUserId`, written when an admin impersonates through the panel.
  /// Lives in global storage because it must be readable while the
  /// impersonated account — not the admin's — is the active scope.
  String get impersonationMarker => _get('auth.impersonation', '');
  set impersonationMarker(String v) =>
      _set('auth.impersonation', v.isEmpty ? null : v);

  Future<AccountSession> _upsertSession(
    String? host,
    String token,
    String? sessionId,
    String userId, {
    required bool replaceExisting,
    required bool allowActiveSession,
  }) async {
    if (token.isEmpty || userId.isEmpty) {
      throw const AccountAuthException(
        AccountAuthException.missingSession,
        'The login response did not include a usable session.',
      );
    }
    final scope = AccountScope.forHost(host, userId);
    final sessions = _sessions();
    final active = activeSessionFor(host);
    if (!allowActiveSession && active != null) {
      throw const AccountAuthException(
        AccountAuthException.activeSessionExists,
        'Save the current account before adding another one.',
      );
    }
    final index = sessions.indexWhere((s) => s.scope == scope);
    final previous = index < 0 ? null : sessions[index];
    if (previous != null && !replaceExisting) {
      throw const AccountAuthException(
        AccountAuthException.duplicateLogin,
        'That account is already saved on this device.',
      );
    }
    final session = AccountSession(
      scope: scope,
      token: token,
      sessionId: sessionId ?? '',
      cachedName: previous?.cachedName,
      cachedAvatar: previous?.cachedAvatar,
    );
    if (index < 0) {
      sessions.add(session);
    } else {
      sessions[index] = session;
    }
    final activeMap = _activeSessions()..[scope.hostKey] = scope.userId;
    _writeAuthIndex(sessions, activeMap);
    await _adoptLegacyAccountData(scope);
    await flushStorage();
    _openAccountScope(scope, notify: false, force: true);
    notifyListeners();
    return session;
  }

  /// Adds a newly authenticated session. The current account must already be
  /// stowed; attempting to save the same user twice throws `dup_login`, as in
  /// the upstream auth store.
  Future<AccountSession> addSession(
    String? host,
    String token,
    String? sessionId,
    String userId,
  ) => _upsertSession(
    host,
    token,
    sessionId,
    userId,
    replaceExisting: false,
    allowActiveSession: false,
  );

  /// Replaces an existing remembered token (used by explicit token login) or
  /// inserts a session when no account is active.
  Future<AccountSession> upsertSession(
    String? host,
    String token,
    String? sessionId,
    String userId,
  ) => _upsertSession(
    host,
    token,
    sessionId,
    userId,
    replaceExisting: true,
    allowActiveSession: true,
  );

  /// Marks a session durable after the first successful gateway Ready.
  void markSessionValid(String? host, String userId) {
    final sessions = _sessions();
    final index = sessions.indexWhere(
      (s) => s.scope == AccountScope.forHost(host, userId),
    );
    if (index < 0 || sessions[index].valid) return;
    sessions[index] = sessions[index].copyWith(valid: true);
    _writeAuthIndex(sessions, _activeSessions());
    notifyListeners();
  }

  /// Stores the label/avatar shown for inactive accounts in the switcher.
  void cacheSessionProfile(
    String? host,
    String userId, {
    String? displayName,
    String? avatarUrl,
  }) {
    final sessions = _sessions();
    final index = sessions.indexWhere(
      (s) => s.scope == AccountScope.forHost(host, userId),
    );
    if (index < 0) return;
    final next = sessions[index].copyWith(
      cachedName: displayName,
      cachedAvatar: avatarUrl,
    );
    if (next.cachedName == sessions[index].cachedName &&
        next.cachedAvatar == sessions[index].cachedAvatar) {
      return;
    }
    sessions[index] = next;
    _writeAuthIndex(sessions, _activeSessions());
    notifyListeners();
  }

  /// Makes a remembered session active for its host and opens its storage.
  /// Pending writes are drained first so the target scope can never observe a
  /// partially-written previous account or lose writes still in the queue.
  Future<void> activateSession(String? host, String userId) async {
    final session = sessionFor(host, userId);
    if (session == null) {
      throw const AccountAuthException(
        AccountAuthException.missingSession,
        'That account is no longer saved on this device.',
      );
    }
    await flushStorage();
    final active = _activeSessions()..[session.hostKey] = session.userId;
    _writeAuthIndex(_sessions(), active);
    _openAccountScope(session.scope, notify: false, force: true);
    notifyListeners();
  }

  /// Stows the active session without deleting it server-side, leaving no
  /// active account so the login flow can add another one.
  AccountSession? holdActiveSession(String? host) {
    final active = activeSessionFor(host);
    if (active == null) return null;
    final activeMap = _activeSessions()..remove(active.hostKey);
    _writeAuthIndex(_sessions(), activeMap);
    _openAccountScope(null, notify: false);
    notifyListeners();
    return active;
  }

  /// Removes a session locally and deletes its orphaned account-local storage.
  /// Server-side revocation is the caller's responsibility.
  Future<void> removeSession(String? host, String userId) async {
    final scope = AccountScope.forHost(host, userId);
    final sessions = _sessions()..removeWhere((s) => s.scope == scope);
    final activeMap = _activeSessions();
    final wasActive = activeMap[scope.hostKey] == userId;
    if (wasActive) activeMap.remove(scope.hostKey);
    _writeAuthIndex(sessions, activeMap);
    if (wasActive) _openAccountScope(null, notify: false);
    notifyListeners();
    await removeAccountStorage(scope);
    await pruneOrphanedAccountData();
  }

  /// Deletes every physical key belonging to [scope].
  Future<void> removeAccountStorage(AccountScope scope) async {
    final prefix = AccountStorageKeys.prefixFor(scope);
    _syncQueuesByScope.remove(_syncQueueScopeKey(scope));
    if (_accountScope == scope) _syncQueue = <String>{};
    final removals = <Future<void>>[
      for (final key in _prefs.getKeys())
        if (key.startsWith(prefix))
          _enqueueWrite(key, () => _prefs.remove(key)),
    ];
    if (_accountScope == scope) _accountData = {};
    await Future.wait(removals, eagerError: false);
  }

  /// Removes physical account keys whose `(host, userId)` identity is absent
  /// from both the active and saved session indexes.
  Future<void> pruneOrphanedAccountData() async {
    final known = _sessions().map((s) => s.scope).toSet();
    final knownQueueKeys = known.map(_syncQueueScopeKey).toSet();
    _syncQueuesByScope.removeWhere(
      (key, _) =>
          key != _syncQueueScopeKey(null) && !knownQueueKeys.contains(key),
    );
    final removals = <Future<void>>[
      for (final key in _prefs.getKeys())
        if (key.startsWith(AccountStorageKeys.accountPrefix) &&
            (AccountStorageKeys.parse(key)?.$1 == null ||
                !known.contains(AccountStorageKeys.parse(key)!.$1)))
          _enqueueWrite(key, () => _prefs.remove(key)),
    ];
    await Future.wait(removals, eagerError: false);
  }

  Future<void> _adoptLegacyAccountData(AccountScope scope) async {
    final raw = _globalData['auth.legacyAccountData'];
    if (raw is! Map || raw.isEmpty) return;
    final pending = Map<String, dynamic>.from(raw);
    for (final entry in pending.entries) {
      if (AccountStorageKeys.isAccountScopedKey(entry.key)) {
        await _writeAccountValue(scope, entry.key, entry.value);
      }
    }
    _globalData.remove('auth.legacyAccountData');
    _persistGlobal();
  }

  /// One-time migration from the pre-multi-account flat key layout. Existing
  /// unscoped account keys belonged to the single legacy active account; if
  /// no session exists they are preserved in `auth.legacyAccountData` and
  /// adopted by the first account that later logs in.
  Future<void> _migrateAccountStorage() async {
    final sessions = _sessions();
    final active = _activeSessions();
    var authChanged = false;
    var globalChanged = _globalDirtyOnLoad;
    final alreadyMigrated =
        _globalData[_storageVersionKey] == _currentStorageVersion;

    if (!alreadyMigrated) {
      // auth.<host>.{token,sessionId,userId} was the single-session format.
      final legacyAuth = RegExp(r'^auth\.(.+)\.(token|sessionId|userId)$');
      final grouped = <String, Map<String, String?>>{};
      for (final key in _globalData.keys.toList()) {
        final match = legacyAuth.firstMatch(key);
        if (match == null) continue;
        final host = match.group(1)!;
        final field = match.group(2)!;
        final value = _globalData.remove(key);
        (grouped[host] ??= {})[field] = value as String?;
        authChanged = true;
        globalChanged = true;
      }
      for (final entry in grouped.entries) {
        final fields = entry.value;
        final token = fields['token'];
        final userId = fields['userId'];
        if (token == null ||
            token.isEmpty ||
            userId == null ||
            userId.isEmpty) {
          continue;
        }
        final scope = AccountScope.forHost(
          entry.key == AccountStorageKeys.defaultHostKey ? null : entry.key,
          userId,
        );
        final index = sessions.indexWhere((s) => s.scope == scope);
        final previous = index < 0 ? null : sessions[index];
        final migrated = AccountSession(
          scope: scope,
          token: token,
          sessionId: fields['sessionId'] ?? '',
          cachedName: previous?.cachedName,
          cachedAvatar: previous?.cachedAvatar,
          valid: true,
        );
        if (index < 0) {
          sessions.add(migrated);
        } else {
          sessions[index] = migrated;
        }
        active[scope.hostKey] = scope.userId;
      }
    }

    // Invalid sessions are only useful while their first connect is in
    // progress. If the process stopped before Ready, discard them exactly like
    // upstream `cleanSes` rather than resurrecting a half-created login.
    final beforePrune = sessions.length;
    sessions.removeWhere((s) => !s.valid);
    authChanged = authChanged || beforePrune != sessions.length;
    final beforeActive = active.length;
    active.removeWhere(
      (hostKey, userId) =>
          !sessions.any((s) => s.hostKey == hostKey && s.userId == userId),
    );
    authChanged = authChanged || beforeActive != active.length;

    if (!alreadyMigrated) {
      // Pull pre-multi-account account keys out of the device-global document.
      final legacyAccountData = <String, dynamic>{};
      for (final key in _globalData.keys.toList()) {
        if (!AccountStorageKeys.isAccountScopedKey(key)) continue;
        legacyAccountData[key] = _globalData.remove(key);
        globalChanged = true;
      }

      AccountScope? migrationTarget;
      final defaultUser = active[AccountStorageKeys.defaultHostKey];
      if (defaultUser != null) {
        migrationTarget = AccountScope(
          hostKey: AccountStorageKeys.defaultHostKey,
          userId: defaultUser,
        );
      } else if (active.isNotEmpty) {
        final first = active.entries.first;
        migrationTarget = AccountScope(hostKey: first.key, userId: first.value);
      } else if (sessions.isNotEmpty) {
        migrationTarget = sessions.first.scope;
      }

      if (legacyAccountData.isNotEmpty) {
        if (migrationTarget == null) {
          final pending = Map<String, dynamic>.from(
            (_globalData['auth.legacyAccountData'] as Map?) ?? const {},
          )..addAll(legacyAccountData);
          _globalData['auth.legacyAccountData'] = pending;
        } else {
          for (final entry in legacyAccountData.entries) {
            await _writeAccountValue(migrationTarget, entry.key, entry.value);
          }
        }
      }

      if (migrationTarget != null) {
        await _adoptLegacyAccountData(migrationTarget);
      }
      _globalData[_storageVersionKey] = _currentStorageVersion;
      globalChanged = true;
    }

    if (authChanged) _writeAuthIndex(sessions, active);
    if (globalChanged || authChanged) {
      _persistGlobal();
      await flushStorage();
    }
    await pruneOrphanedAccountData();
    await flushStorage();

    _openAccountScope(activeSessionFor(null)?.scope, notify: false);
  }

  // --- theme ---
  String get mode => _get('theme.mode', 'system');
  set mode(String v) => _set('theme.mode', v);
  String get m3Accent => _get('theme.m3Accent', '#5470ec');
  set m3Accent(String v) => _set('theme.m3Accent', v);
  double get m3Contrast => _get<num>('theme.m3Contrast', 0).toDouble();
  set m3Contrast(double v) => _set('theme.m3Contrast', v);
  String get m3Variant => _get('theme.m3Variant', 'tonal_spot');
  set m3Variant(String v) => _set('theme.m3Variant', v);
  String get interfaceFont => _get('theme.interfaceFont', 'Inter');
  set interfaceFont(String v) => _set('theme.interfaceFont', v);
  String get monospaceFont => _get('theme.monospaceFont', 'Fira Code');
  set monospaceFont(String v) => _set('theme.monospaceFont', v);
  bool get blur => _get('theme.blur', true);
  set blur(bool v) => _set('theme.blur', v);
  double get messageSize => _get<num>('theme.messageSize', 14).toDouble();
  set messageSize(double v) => _set('theme.messageSize', v);
  double get messageGroupSpacing =>
      _get<num>('theme.messageGroupSpacing', 12).toDouble();
  set messageGroupSpacing(double v) => _set('theme.messageGroupSpacing', v);

  /// Avatar corner radius as a percentage (0 = square, 50 = circular).
  double get avatarRadius => _get<num>(
    'theme.avatarRadius',
    50,
  ).toDouble().clamp(0.0, 50.0).toDouble();
  set avatarRadius(double v) =>
      _set('theme.avatarRadius', v.clamp(0.0, 50.0).toDouble());

  // --- settings ---
  String get desktopNotifications =>
      _get('settings.notifications:desktop', 'default');
  set desktopNotifications(String v) =>
      _set('settings.notifications:desktop', v);
  String get pushNotifications =>
      _get('settings.notifications:push', 'default');
  set pushNotifications(String v) => _set('settings.notifications:push', v);

  /// Whether the Android foreground service keeps the realtime connection
  /// alive in the background. Default on: realtime delivery is the point of
  /// a chat app, and the cost is only the silent persistent notification.
  bool get realtimeKeepalive =>
      _get('settings.notifications:realtime_keepalive', true);
  set realtimeKeepalive(bool v) =>
      _set('settings.notifications:realtime_keepalive', v);
  String get unicodeEmoji =>
      _get('settings.appearance:unicode_emoji', 'fluent-3d');
  set unicodeEmoji(String v) => _set('settings.appearance:unicode_emoji', v);
  bool get showSendButton =>
      _get('settings.accessibility:show_send_button', true);
  set showSendButton(bool v) =>
      _set('settings.accessibility:show_send_button', v);
  bool get showUnreadConversations =>
      _get('settings.accessibility:show_unread_conversations', true);
  set showUnreadConversations(bool v) =>
      _set('settings.accessibility:show_unread_conversations', v);
  bool get reducedMotion =>
      _get('settings.accessibility:reduced_motion', false);
  set reducedMotion(bool v) => _set('settings.accessibility:reduced_motion', v);

  /// True when the in-app reduced-motion setting or the platform's own
  /// accessibility setting asks for motion to be minimised.
  bool reduceMotion(BuildContext context) =>
      reducedMotion || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
  bool get compactMode => _get('settings.appearance:compact_mode', false);
  set compactMode(bool v) => _set('settings.appearance:compact_mode', v);

  /// Per-user server-identity display overrides (Android's experimental
  /// ServerIdentityOptionsSheet). They are account-local preference state and
  /// intentionally do not sync across devices.
  bool serverIdentityShowUsernameDiscriminator(String userId) => _get(
    'settings.serverIdentityOptions.$userId.showUsernameDiscriminator',
    false,
  );
  void setServerIdentityShowUsernameDiscriminator(String userId, bool value) =>
      _set(
        'settings.serverIdentityOptions.$userId.showUsernameDiscriminator',
        value,
      );

  bool serverIdentityIgnoreAvatar(String userId) =>
      _get('settings.serverIdentityOptions.$userId.ignoreServerAvatar', false);
  void setServerIdentityIgnoreAvatar(String userId, bool value) =>
      _set('settings.serverIdentityOptions.$userId.ignoreServerAvatar', value);
  bool get autoplayGifOnHover =>
      _get('settings.accessibility:autoplay_gif_on_hover', false);
  set autoplayGifOnHover(bool v) =>
      _set('settings.accessibility:autoplay_gif_on_hover', v);

  // --- locale ---
  String get lang => _get('locale.lang', preferredLanguageCode());
  set lang(String v) => _set('locale.lang', v);
  String get dateFormat => _get('locale.dateFormat', 'DD/MM/YYYY');
  set dateFormat(String v) => _set('locale.dateFormat', v);
  String get timeFormat => _get('locale.timeFormat', 'HH:mm');
  set timeFormat(String v) => _set('locale.timeFormat', v);

  // --- sounds ---
  bool soundEnabled(String key) => _get('sounds.$key', true);
  void toggleSound(String key) => _set('sounds.$key', !soundEnabled(key));

  // --- voice ---
  String? get audioInput =>
      _get<String?>('voice.preferredAudioInputDevice', null);
  set audioInput(String? v) => _set('voice.preferredAudioInputDevice', v);
  String? get audioOutput =>
      _get<String?>('voice.preferredAudioOutputDevice', null);
  set audioOutput(String? v) => _set('voice.preferredAudioOutputDevice', v);
  String? get videoInput => _get<String?>('voice.preferredVideoDevice', null);
  set videoInput(String? v) => _set('voice.preferredVideoDevice', v);
  bool get echoCancellation => _get('voice.echoCancellation', true);
  set echoCancellation(bool v) => _set('voice.echoCancellation', v);
  String get noiseSuppression => _get('voice.noiseSupression', 'enhanced');
  set noiseSuppression(String v) => _set('voice.noiseSupression', v);
  bool get autoGainControl => _get('voice.autoGainControl', true);
  set autoGainControl(bool v) => _set('voice.autoGainControl', v);
  String get screenShareQuality => _get('voice.screenShareQuality', 'low');
  set screenShareQuality(String v) => _set('voice.screenShareQuality', v);
  bool get screenShareQualityAsk => _get('voice.screenShareQualityAsk', true);
  set screenShareQualityAsk(bool v) => _set('voice.screenShareQualityAsk', v);
  bool get screenShareAudio => _get('voice.screenShareAudio', true);
  set screenShareAudio(bool v) => _set('voice.screenShareAudio', v);
  double get inputVolume => _get<num>('voice.inputVolume', 1).toDouble();
  set inputVolume(double v) => _set('voice.inputVolume', v);
  double get outputVolume => _get<num>('voice.outputVolume', 1).toDouble();
  set outputVolume(double v) => _set('voice.outputVolume', v);
  bool get deafen => _get('voice.deafen', false);
  set deafen(bool v) => _set('voice.deafen', v);
  bool get micOn => _get('voice.micOn', true);
  set micOn(bool v) => _set('voice.micOn', v);
  String get inputMode {
    final mode = _get('voice.inputMode', 'voice_activity');
    return mode == 'push_to_talk' ? mode : 'voice_activity';
  }

  set inputMode(String v) => _set(
    'voice.inputMode',
    v == 'push_to_talk' ? 'push_to_talk' : 'voice_activity',
  );
  int get pushToTalkReleaseDelay => _get<num>(
    'voice.pushToTalkReleaseDelay',
    200,
  ).toInt().clamp(0, 2000).toInt();
  set pushToTalkReleaseDelay(int v) =>
      _set('voice.pushToTalkReleaseDelay', v.clamp(0, 2000));
  bool get joinOnDoubleClick => _get('voice.joinOnDoubleClick', true);
  set joinOnDoubleClick(bool v) => _set('voice.joinOnDoubleClick', v);

  // --- keybinds ---
  List<String>? _keybindStringList(String key) {
    final value = _globalData[key];
    if (value is! List) return null;
    return [
      for (final part in value)
        if (part is String) part,
    ];
  }

  List<String>? keybindOverride(String action) =>
      _keybindStringList('keybinds.overrides.$action');
  List<String>? keybindCodes(String action) =>
      _keybindStringList('keybinds.codes.$action');
  void setKeybindOverride(
    String action,
    List<String>? sequence,
    List<String>? codes,
  ) {
    _set('keybinds.overrides.$action', sequence);
    _set('keybinds.codes.$action', sequence == null ? null : codes);
  }

  // --- desktop (native) ---
  bool get minimiseToTray => _get('native.minimiseToTray', false);
  set minimiseToTray(bool v) => _set('native.minimiseToTray', v);
  bool get startMinimisedToTray => _get('native.startMinimisedToTray', false);
  set startMinimisedToTray(bool v) => _set('native.startMinimisedToTray', v);
  bool get customFrame => _get('native.customFrame', true);
  set customFrame(bool v) => _set('native.customFrame', v);
  bool get discordRpc => _get('native.discordRpc', false);
  set discordRpc(bool v) => _set('native.discordRpc', v);
  bool get spellchecker => _get('native.spellchecker', true);
  set spellchecker(bool v) => _set('native.spellchecker', v);
  bool get hardwareAcceleration => _get('native.hardwareAcceleration', true);
  set hardwareAcceleration(bool v) => _set('native.hardwareAcceleration', v);

  // --- auth compatibility accessors / layout ---
  // New multi-account code should use the AccountSession methods above. These
  // accessors keep older call sites working while the auth data itself lives
  // in the multi-session index.
  String? tokenFor(String? host) {
    final token = activeSessionFor(host)?.token;
    return token == null || token.isEmpty ? null : token;
  }

  String? sessionIdFor(String? host) {
    final id = activeSessionFor(host)?.sessionId;
    return id == null || id.isEmpty ? null : id;
  }

  String? userIdFor(String? host) => activeSessionFor(host)?.userId;

  /// Legacy single-session mutation. Prefer [addSession], [upsertSession],
  /// [holdActiveSession], and [removeSession] in new code.
  void setSession(
    String? host,
    String? token,
    String? sessionId,
    String? userId,
  ) {
    if (token == null || userId == null) {
      final active = activeSessionFor(host);
      if (active != null) unawaited(removeSession(host, active.userId));
      return;
    }
    unawaited(upsertSession(host, token, sessionId, userId));
  }

  /// Boolean UI section state (member sidebar, mature confirmation, collapsed categories ...).
  bool sectionState(String key, bool fallback) =>
      _get<bool>('layout.sections.$key', fallback);
  void setSectionState(String key, bool value) =>
      _set('layout.sections.$key', value);
  void toggleSectionState(String key, bool fallback) =>
      setSectionState(key, !sectionState(key, fallback));

  String get lastActivePath => _get('layout.lastActivePath', '/');
  set lastActivePath(String v) => _set('layout.lastActivePath', v);
  String? get nextPath => _get<String?>('layout.nextPath', null);
  set nextPath(String? v) => _set('layout.nextPath', v);
  String? get savedPush => _get<String?>('push.subscription', null);
  set savedPush(String? v) => _set('push.subscription', v);

  // --- link safety ---
  List<String> get trustedOrigins =>
      (_get<List>('linkSafety.savedOrigins', const [])).cast<String>();
  bool isTrusted(Uri u) => u.hasAuthority && trustedOrigins.contains(u.origin);
  void trustOrigin(Uri u) {
    if (!u.hasAuthority || trustedOrigins.contains(u.origin)) return;
    _set('linkSafety.savedOrigins', [...trustedOrigins, u.origin]);
  }

  // --- per-user voice settings ---
  double userVolume(String id) =>
      (_map('voice.userVolumes')[id] as num?)?.toDouble() ?? 1.0;
  void setUserVolume(String id, double v) {
    final m = _map('voice.userVolumes')..[id] = v;
    _set('voice.userVolumes', m);
  }

  bool userMuted(String id) => _map('voice.userMutes')[id] == true;
  void setUserMuted(String id, bool v) {
    final m = _map('voice.userMutes');
    v ? m[id] = true : m.remove(id);
    _set('voice.userMutes', m);
  }

  double screenShareVolume(String id) =>
      (_map('voice.screenShareVolumes')[id] as num?)?.toDouble() ?? 1.0;
  void setScreenShareVolume(String id, double v) {
    final m = _map('voice.screenShareVolumes')..[id] = v;
    _set('voice.screenShareVolumes', m);
  }

  bool screenShareMuted(String id) =>
      _map('voice.screenShareMutes')[id] == true;
  void setScreenShareMuted(String id, bool v) {
    final m = _map('voice.screenShareMutes');
    v ? m[id] = true : m.remove(id);
    _set('voice.screenShareMutes', m);
  }

  // --- per server/channel notification options ---
  Map<String, dynamic> _map(String k) =>
      Map<String, dynamic>.from(_get<Map>(k, {}));

  /// kind is 'server' or 'channel'; value is all | mention | none.
  String? notifFor(String kind, String id) =>
      _map('notif.$kind')[id] as String?;
  void setNotif(String kind, String id, String? v) {
    final m = _map('notif.$kind');
    v == null ? m.remove(id) : m[id] = v;
    _set('notif.$kind', m);
    touchSync('notifications');
  }

  /// Milliseconds since epoch; -1 means muted forever.
  int? mutedUntil(String kind, String id) =>
      (_map('mute.$kind')[id] as num?)?.toInt();
  void setMute(String kind, String id, int? until) {
    final m = _map('mute.$kind');
    until == null ? m.remove(id) : m[id] = until;
    _set('mute.$kind', m);
    touchSync('notifications');
  }

  bool isMuted(String kind, String id) {
    final u = mutedUntil(kind, id);
    return u != null && (u == -1 || u > DateTime.now().millisecondsSinceEpoch);
  }

  // --- favourite GIFs/emojis and emoji usage ---
  static const _favouritesKey = 'favourites.store';
  static const _recencyHalflifeMs = 7 * 24 * 60 * 60 * 1000;

  Map<String, dynamic> _favouritesData() =>
      Map<String, dynamic>.from(_get<Map>(_favouritesKey, const {}));

  static bool _validDate(Object? value) =>
      value is String && DateTime.tryParse(value) != null;

  static List<Map<String, dynamic>> _gifList(Object? value) => [
    if (value is List)
      for (final entry in value)
        if (entry is Map &&
            entry['url'] is String &&
            (entry['url'] as String).isNotEmpty &&
            entry['name'] is String &&
            (entry['name'] as String).isNotEmpty &&
            entry['preview'] is String &&
            (entry['preview'] as String).isNotEmpty &&
            _validDate(entry['favouritedAt']))
          {
            'url': entry['url'],
            'name': entry['name'],
            'preview': entry['preview'],
            'favouritedAt': entry['favouritedAt'],
            if (entry['image'] is bool) 'image': entry['image'] == true,
            // Flutter carries gifbox dimensions/ids as a forward-compatible
            // extension. Web simply strips unknown keys when it cleans the
            // store, so these must be optional and independently validated.
            if (entry['width'] is num && (entry['width'] as num) > 0)
              'width': (entry['width'] as num).toDouble(),
            if (entry['height'] is num && (entry['height'] as num) > 0)
              'height': (entry['height'] as num).toDouble(),
            if (entry['id'] is String && (entry['id'] as String).isNotEmpty)
              'id': entry['id'],
          },
  ];

  static List<Map<String, dynamic>> _emojiFavouriteList(Object? value) => [
    if (value is List)
      for (final entry in value)
        if (entry is Map &&
            entry['id'] is String &&
            _validDate(entry['favouritedAt']))
          Map<String, dynamic>.from(entry),
  ];

  static Map<String, dynamic> _emojiUsageMap(Object? value) {
    final out = <String, dynamic>{};
    if (value is! Map) return out;
    for (final entry in value.entries) {
      final key = entry.key;
      final usage = entry.value;
      if (key is! String || usage is! Map) continue;
      final lastUsed = usage['lastUsed'];
      final score = usage['score'];
      if (!_validDate(lastUsed) || score is! num) continue;
      // Match the web cleaner: extremely rare/old usage is trimmed instead
      // of being synced forever.
      final elapsed = DateTime.now()
          .toUtc()
          .difference(DateTime.parse(lastUsed as String).toUtc())
          .inMilliseconds
          .clamp(0, 1 << 31);
      if (_emojiScore(score, elapsed) < 0.001) continue;
      out[key] = {'lastUsed': lastUsed, 'score': score.toDouble()};
    }
    return out;
  }

  static Map<String, dynamic> _emojiData(Object? value) {
    final map = value is Map ? value : const {};
    return {
      'favourites': _emojiFavouriteList(map['favourites']),
      'usageMap': _emojiUsageMap(map['usageMap']),
    };
  }

  /// Serialised shape shared with the web client's `favourites` sync key:
  /// `{gifs: [...], emojis: {favourites: [...], usageMap: {...}}}`.
  Map<String, dynamic> _exportFavourites() {
    final data = _favouritesData();
    return {
      'gifs': _gifList(data['gifs']),
      'emojis': _emojiData(data['emojis']),
    };
  }

  void _saveFavourites({
    List<Map<String, dynamic>>? gifs,
    Map<String, dynamic>? emojis,
  }) {
    final data = _favouritesData();
    _set(_favouritesKey, {
      'gifs': gifs ?? _gifList(data['gifs']),
      'emojis': emojis ?? _emojiData(data['emojis']),
    });
    // Every local mutation marks the store dirty for the next upload, like
    // the upstream AbstractStore -> Sync.touch wiring.
    touchSync('favourites');
  }

  /// Favourite GIFs in insertion order. Dates are ISO-8601 strings.
  List<Map<String, dynamic>> get favouriteGifs =>
      _gifList(_favouritesData()['gifs']);

  bool isFavouriteGif(String url) =>
      favouriteGifs.any((gif) => gif['url'] == url);

  Map<String, dynamic>? get mostRecentFavouriteGif {
    final gifs = favouriteGifs;
    if (gifs.isEmpty) return null;
    return gifs.reduce((a, b) {
      final at = DateTime.parse(a['favouritedAt'] as String);
      final bt = DateTime.parse(b['favouritedAt'] as String);
      return at.isAfter(bt) ? a : b;
    });
  }

  void toggleFavouriteGif({
    required String url,
    required String preview,
    String? name,
    bool image = false,
    double? width,
    double? height,
    String? gifboxId,
  }) {
    final gifs = favouriteGifs;
    final index = gifs.indexWhere((gif) => gif['url'] == url);
    if (index >= 0) {
      gifs.removeAt(index);
    } else {
      gifs.add({
        'url': url,
        'name': name ?? url,
        'preview': preview,
        'favouritedAt': DateTime.now().toUtc().toIso8601String(),
        'image': image,
        if (width != null && width > 0) 'width': width,
        if (height != null && height > 0) 'height': height,
        'id': ?gifboxId,
      });
    }
    _saveFavourites(gifs: gifs);
  }

  /// Favourite emoji IDs in insertion order. Unicode emoji are stored as
  /// their canonical first shorthand; custom emoji are stored by ULID.
  List<String> get favouriteEmojiIds => [
    for (final entry
        in _emojiData(_favouritesData()['emojis'])['favourites'] as List)
      (entry as Map)['id'] as String,
  ];

  bool isFavouriteEmoji(String id) => favouriteEmojiIds.contains(id);

  void toggleFavouriteEmoji(String id) {
    final emojis = _emojiData(_favouritesData()['emojis']);
    final favourites = _emojiFavouriteList(emojis['favourites']);
    final index = favourites.indexWhere((entry) => entry['id'] == id);
    if (index >= 0) {
      favourites.removeAt(index);
    } else {
      favourites.add({
        'id': id,
        'favouritedAt': DateTime.now().toUtc().toIso8601String(),
      });
    }
    emojis['favourites'] = favourites;
    _saveFavourites(emojis: emojis);
  }

  static double _emojiScore(num score, int elapsedMs) =>
      score.toDouble() * math.pow(0.5, elapsedMs / _recencyHalflifeMs);

  /// Records an emoji use with the same exponentially-decaying frequency
  /// algorithm as the web client. Frequent recent use outranks old use.
  void recordEmojiUse(String id) {
    final now = DateTime.now().toUtc();
    final emojis = _emojiData(_favouritesData()['emojis']);
    final usageMap = _emojiUsageMap(emojis['usageMap']);
    final previous = usageMap[id] as Map?;
    final previousLastUsed = previous?['lastUsed'] is String
        ? DateTime.tryParse(previous!['lastUsed'] as String)
        : null;
    final elapsed = previousLastUsed == null
        ? 0
        : now.difference(previousLastUsed).inMilliseconds.clamp(0, 1 << 31);
    final score = _emojiScore((previous?['score'] as num?) ?? 0, elapsed) + 1;
    usageMap[id] = {'lastUsed': now.toIso8601String(), 'score': score};
    usageMap.removeWhere((key, value) {
      final used = DateTime.tryParse((value as Map)['lastUsed'] as String);
      if (used == null) return true;
      final age = now.difference(used).inMilliseconds.clamp(0, 1 << 31);
      return _emojiScore((value['score'] as num?) ?? 0, age) < 0.001;
    });
    emojis['usageMap'] = usageMap;
    _saveFavourites(emojis: emojis);
  }

  /// Most-used emoji IDs, highest decayed score first.
  List<String> topEmojiIds([int count = 27]) {
    final now = DateTime.now().toUtc();
    final usage = _emojiUsageMap(
      _emojiData(_favouritesData()['emojis'])['usageMap'],
    ).entries.toList();
    num decayed(MapEntry<String, dynamic> entry) {
      final map = entry.value as Map;
      final used = DateTime.parse(map['lastUsed'] as String);
      final elapsed = now.difference(used).inMilliseconds.clamp(0, 1 << 31);
      return _emojiScore((map['score'] as num?) ?? 0, elapsed);
    }

    usage.sort((a, b) => decayed(b).compareTo(decayed(a)));
    return [
      for (final entry in usage.take(count))
        if (decayed(entry) >= 0.001) entry.key,
    ];
  }

  // --- raw access for stores kept in sync across devices ---
  T? raw<T>(String key) {
    final v = AccountStorageKeys.isAccountScopedKey(key)
        ? _accountData[key]
        : _globalData[key];
    return v is T ? v : null;
  }

  /// Writes a value; pass [syncKey] to queue the matching synced store for upload.
  void setRaw(String key, Object? value, {String? syncKey}) {
    _set(key, value);
    if (syncKey != null) touchSync(syncKey);
  }

  // --- cross-device sync (ordering, notifications, server folders, release notes) ---
  static const syncKeys = [
    'favourites',
    'ordering',
    'notifications',
    'release-notes',
    'server-folders',
  ];
  static String _syncQueueScopeKey(AccountScope? scope) =>
      scope?.stableKey ?? 'device:anonymous';
  final Map<String, Set<String>> _syncQueuesByScope = {};
  Set<String> _syncQueue = {};

  /// Dirty sync keys for the CURRENT account scope. Inactive scopes retain
  /// their own queues internally and re-expose them when switched back to.
  Set<String> get syncQueue => _syncQueue;
  void Function()? onSyncQueued;

  /// Requeues keys produced by [scope] after an upload failure. This is
  /// deliberately scope-aware: the network response may finish after the user
  /// switched accounts, and writing into the current queue would upload the
  /// wrong account's settings next.
  void requeueSyncFor(AccountScope? scope, Iterable<String> keys) {
    if (keys.isEmpty) return;
    _syncQueuesByScope
        .putIfAbsent(_syncQueueScopeKey(scope), () => <String>{})
        .addAll(keys);
  }

  /// Registered by AccountDraftStore; ClientStore invokes it when a channel
  /// disappears server-side so persistent drafts are pruned.
  void Function(String channelId)? pruneChannelDraft;

  /// Bulk variant used after Ready: channels deleted or lost while this
  /// account was inactive are absent from the hydrated collection.
  void Function(bool Function(String channelId) isAlive)?
  pruneDraftsMissingChannels;

  int revision(String key) =>
      (_map('sync.revision')[key] as num?)?.toInt() ?? 0;
  void _setRevision(String key, int ts) {
    final m = _map('sync.revision')..[key] = ts;
    _set('sync.revision', m);
  }

  void touchSync(String key) {
    _setRevision(key, DateTime.now().millisecondsSinceEpoch);
    syncQueue.add(key);
    onSyncQueued?.call();
  }

  /// Takes the queued keys, stamping them for upload.
  ({int ts, Map<String, String> payload}) takeSyncPayload() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final payload = {for (final k in syncQueue) k: exportSync(k)};
    for (final k in syncQueue) {
      _setRevision(k, ts);
    }
    syncQueue.clear();
    return (ts: ts, payload: payload);
  }

  String exportSync(String key) {
    switch (key) {
      case 'favourites':
        return jsonEncode(_exportFavourites());
      case 'ordering':
        final sidebar = raw<List>('ordering.serverSidebar');
        return jsonEncode({
          'servers': raw<List>('ordering.servers') ?? const [],
          'serverSidebar': ?sidebar,
        });
      case 'server-folders':
        return jsonEncode({'folders': raw<List>('folders.list') ?? const []});
      case 'notifications':
        final now = DateTime.now().millisecondsSinceEpoch;
        Map<String, dynamic> mutes(String kind) => {
          for (final e in _map('mute.$kind').entries)
            if (e.value == -1 || (e.value as num) > now)
              e.key: e.value == -1 ? <String, dynamic>{} : {'until': e.value},
        };
        return jsonEncode({
          'server': _map('notif.server'),
          'channel': _map('notif.channel'),
          'server_mutes': mutes('server'),
          'channel_mutes': mutes('channel'),
        });
      default:
        return jsonEncode(
          raw<Map>('sync.releaseNotes') ?? {'lastSeenId': '', 'lastSeenAt': ''},
        );
    }
  }

  /// Merges remote data; newer remote revisions replace local, older ones trigger a re-upload.
  void importSync(String key, int ts, String data) {
    if (!syncKeys.contains(key)) return;
    Map<String, dynamic> parsed;
    try {
      parsed = (jsonDecode(data) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    final local = revision(key);
    if (local == 0 || ts > local) {
      _setRevision(key, ts);
      switch (key) {
        case 'favourites':
          // Last-write-wins: a newer remote revision replaces the whole
          // store, re-validated through the same cleaners as local writes.
          _set(_favouritesKey, {
            'gifs': _gifList(parsed['gifs']),
            'emojis': _emojiData(parsed['emojis']),
          });
        case 'ordering':
          _set('ordering.servers', _stringList(parsed['servers']));
          _set(
            'ordering.serverSidebar',
            parsed['serverSidebar'] is List
                ? _stringList(parsed['serverSidebar'])
                : null,
          );
        case 'server-folders':
          _set(
            'folders.list',
            parsed['folders'] is List ? parsed['folders'] : <dynamic>[],
          );
        case 'notifications':
          final now = DateTime.now().millisecondsSinceEpoch;
          Map<String, dynamic> states(Object? m) => {
            for (final e in ((m as Map?) ?? const {}).entries)
              if (e.value is String) e.key as String: e.value,
          };
          Map<String, dynamic> mutes(Object? m) {
            final out = <String, dynamic>{};
            for (final e in ((m as Map?) ?? const {}).entries) {
              final v = e.value;
              if (v is! Map) continue;
              if (v['until'] == null) {
                out[e.key as String] = -1;
              } else if ((v['until'] as num) > now) {
                out[e.key as String] = v['until'];
              }
            }
            return out;
          }
          _set('notif.server', states(parsed['server']));
          _set('notif.channel', states(parsed['channel']));
          _set('mute.server', mutes(parsed['server_mutes']));
          _set('mute.channel', mutes(parsed['channel_mutes']));
        default:
          _set('sync.releaseNotes', parsed);
      }
    } else if (ts != local) {
      // Upstream compares the cleaned store structurally, not the JSON text:
      // object key ordering is not semantic and must not cause a needless
      // conflict re-upload.
      dynamic exported;
      try {
        exported = jsonDecode(exportSync(key));
      } catch (_) {
        exported = null;
      }
      if (!_jsonDeepEqual(exported, parsed)) touchSync(key);
    }
  }

  static bool _jsonDeepEqual(Object? a, Object? b) {
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final entry in a.entries) {
        if (!b.containsKey(entry.key) ||
            !_jsonDeepEqual(entry.value, b[entry.key])) {
          return false;
        }
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_jsonDeepEqual(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  static List<String> _stringList(Object? v) => [
    if (v is List)
      for (final e in v)
        if (e is String) e,
  ];

  // --- accessibility font scaling ---
  // Additive local setting for the small-items parity batch; kept in one
  // block at the end of the class to avoid colliding with parallel work.
  double get fontScale => _get<num>(
    'settings.accessibility:font_scale',
    1,
  ).toDouble().clamp(0.8, 1.5).toDouble();
  set fontScale(double v) =>
      _set('settings.accessibility:font_scale', v.clamp(0.8, 1.5).toDouble());
}
