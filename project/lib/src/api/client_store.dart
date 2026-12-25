import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

import '../core/css_colour.dart';
import '../core/image_cache.dart';
import '../core/json.dart';
import '../core/links.dart';
import '../core/session_name.dart';
import '../core/timeout_tracker.dart';
import '../state/server_ordering.dart';
import '../state/settings_store.dart';
import 'api_client.dart';
import 'notification_settings.dart';
import 'permissions.dart';
import 'preview_guarded_api_client.dart';
import 'role_preview.dart';
import 'transport.dart';

export '../core/json.dart';

enum LinkState { disconnected, connecting, connected, offline }

enum AuthState { unknown, loggedOut, loggedIn }

String _nonce() {
  const chars = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  final r = Random.secure();
  return List.generate(26, (_) => chars[r.nextInt(chars.length)]).join();
}

/// Gateway frames above this size decode on a worker isolate so large
/// events (Ready, history sync) don't freeze the UI thread.
const _eventDecodeThreshold = 48 * 1024;

Map<String, dynamic> _decodeEvent(String text) =>
    (jsonDecode(text) as Map).cast<String, dynamic>();

/// Holds all synced client state; the Dart equivalent of stoat.js `Client`.
class ClientStore extends ChangeNotifier {
  ClientStore(this.settings, {String? host}) {
    _notificationMuteTracker = ExpiryTracker(_notificationMutesExpired);
    _setHost(host);
    settings.onSyncQueued = _scheduleSyncSave;
  }

  Timer? _syncTimer;
  late final ExpiryTracker _notificationMuteTracker;

  /// Downloads rail icons and avatars of people you talk to in parallel.
  void _prefetchImages() {
    final urls = <String>[
      for (final s in servers.values)
        ?api.fileUrl('icons', s['icon'] as Map?, width: 256),
    ];
    final ids = <String>{
      for (final c in channels.values)
        if (c['channel_type'] == 'DirectMessage' ||
            c['channel_type'] == 'Group')
          ...((c['recipients'] as List?) ?? const []).cast<String>(),
      ...users.values
          .where((u) => u['relationship'] == 'Friend')
          .map((u) => u['_id'] as String),
    };
    for (final id in ids.take(200)) {
      final u = avatarUrl(id, size: 128);
      if (u != null) urls.add(u);
    }
    prefetchImages(urls);
  }

  void _scheduleSyncSave() {
    _syncTimer?.cancel();
    _syncTimer = Timer(const Duration(seconds: 1), _saveSync);
  }

  Future<void> _initialSync() async {
    final generation = _clientGeneration;
    final migrationToken = api.token;
    var fetched = false;
    try {
      final res = await api.post('/sync/settings/fetch', {
        'keys': SettingsStore.syncKeys,
      }) as Map;
      if (generation != _clientGeneration || api.token != migrationToken) {
        return;
      }
      for (final e in res.entries) {
        final v = e.value as List;
        settings.importSync(
          e.key as String,
          (v[0] as num).toInt(),
          v[1] as String,
        );
      }
      fetched = true;
      notifyListeners();
      if (settings.syncQueue.isNotEmpty) {
        _scheduleSyncSave();
      }
    } catch (_) {}
    if (!fetched || generation != _clientGeneration) {
      return;
    }
    try {
      await _migrateLegacyNotificationSettings();
    } catch (_) {}
  }

  Future<void> _saveSync() async {
    if (api.token == null || settings.syncQueue.isEmpty) return;
    final syncScope = settings.accountScope;
    // The payload is captured synchronously while the producing account is
    // still open. The network completion may be much later, so failure must
    // requeue into that captured scope rather than whichever account is active
    // by then.
    final p = settings.takeSyncPayload();
    try {
      await api.request(
        'POST',
        '/sync/settings/set',
        query: {'timestamp': p.ts},
        body: p.payload,
      );
    } catch (_) {
      settings.requeueSyncFor(syncScope, p.payload.keys);
    }
  }

  Future<void> _migrateLegacyNotificationSettings() async {
    final uid = userId;
    if (uid == null || _legacyNotificationMigrationRunning) {
      return;
    }
    final key = 'notifications.backendMigrated.${host ?? dawnchatHost}.$uid';
    if (settings.raw<bool>(key) == true) {
      return;
    }

    final migrationToken = api.token;
    final generation = _clientGeneration;
    _legacyNotificationMigrationRunning = true;
    var complete = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final kind in const ['server', 'channel']) {
        final levels = Map<String, dynamic>.from(
          settings.raw<Map>('notif.$kind') ?? const {},
        );
        final mutes = Map<String, dynamic>.from(
          settings.raw<Map>('mute.$kind') ?? const {},
        );
        final ids = <String>{...levels.keys, ...mutes.keys};
        for (final id in ids) {
          // The migration is fire-and-forget; abort rather than writing old
          // account data if the user logs out or switches account mid-run.
          if (generation != _clientGeneration ||
              userId != uid ||
              api.token != migrationToken) {
            return;
          }
          final known = kind == 'server'
              ? servers.containsKey(id)
              : channels.containsKey(id);
          if (!known) {
            continue;
          }
          final existing = notificationSettings.forTarget(kind, id);

          // A backend row holding Mentions exists only to carry its mute:
          // Mentions-without-mute is deleted as the inherit/default value, so
          // it is not evidence of an explicit cross-device level choice.
          final backendHasExplicitPreference =
              existing != null &&
              existing.preference != NotificationSetting.mentions;
          String? preference = !backendHasExplicitPreference
              ? switch (levels[id]) {
                  'all' => NotificationSetting.allMessages,
                  'mention' => NotificationSetting.mentions,
                  'none' => NotificationSetting.none,
                  _ => null,
                }
              : null;
          final until = (mutes[id] as num?)?.toInt();
          // Very old clients encoded an indefinite mute as the pseudo-level
          // "muted" before mutes moved to their own map.
          final legacyForeverMute = levels[id] == 'muted' && until == null;
          String? mutedUntil;
          if (until == -1 || legacyForeverMute) {
            // Forever mutes are represented as preference None, so they can
            // coexist with (and outlast) an already-synced timed mute.
            if (existing?.preference != NotificationSetting.none) {
              preference = NotificationSetting.none;
            }
          } else if (!((existing?.muteActive()) ?? false) &&
              until != null &&
              until > now) {
            mutedUntil = DateTime.fromMillisecondsSinceEpoch(
              until,
              isUtc: true,
            ).toUtc().toIso8601String();
          }
          if ((preference == null ||
                  preference == NotificationSetting.mentions) &&
              mutedUntil == null) {
            continue;
          }

          final ok = await updateNotificationSettings(
            kind,
            id,
            preference: preference,
            mutedUntil: mutedUntil,
          );
          complete = complete && ok;
        }
      }
    } finally {
      _legacyNotificationMigrationRunning = false;
    }
    if (complete &&
        generation == _clientGeneration &&
        userId == uid &&
        api.token == migrationToken) {
      settings.setRaw(key, true);
    }
  }

  final SettingsStore settings;
  late ApiClient api;
  String? host;
  final GatewayConnection _gateway = GatewayConnection();
  StreamSubscription<GatewayMessage>? _gwSub;

  /// Single-use token from the most recent Ready, presented on the next
  /// reconnect. When the events pod still holds this connection's zombie —
  /// the headless survivor of the dead previous socket — the server replays
  /// everything missed and skips the full Ready build, so reconnects cost
  /// milliseconds instead of re-downloading the entire state.
  String? _resumeToken;
  Future<void> _eventDecodeQueue = Future.value();

  /// Incremented every time the websocket/client state is torn down. Async
  /// decodes and HTTP completions compare against this value before touching
  /// collections, which prevents the previous account's late work from
  /// mutating the newly active account.
  int _clientGeneration = 0;
  int get clientGeneration => _clientGeneration;

  Future<void> _accountMutex = Future.value();

  /// Hooked by PushService. It runs after local writes are drained but before
  /// the active session/token changes, allowing the old account's push binding
  /// to be unregistered and the new account to be bound cleanly.
  Future<void> Function(AccountSession? previous, AccountSession? next)?
  beforeActiveAccountChange;

  /// Hooked by PushService. Invoked for an INACTIVE remembered session that
  /// is about to be removed, while its token is still valid, so the account's
  /// server-side push subscription and platform worker are unregistered
  /// rather than stranded. The active-account teardown path already covers
  /// this via [beforeActiveAccountChange].
  Future<void> Function(AccountSession session)? beforeAccountRemoved;

  bool switchingAccount = false;

  AuthState authState = AuthState.unknown;
  LinkState connection = LinkState.disconnected;
  bool ready = false;
  String? userId;

  final Map<String, Json> users = {};
  final Map<String, Json> servers = {};
  final Map<String, Json> channels = {};
  final Map<String, Map<String, Json>> members = {};
  final Map<String, Json> emojis = {};
  final Map<String, List<Json>> messages = {};
  final Map<String, Set<String>> typing = {};
  final Map<String, Json> unreads = {};
  final Map<String, Map<String, Json>> voiceStates = {};
  final NotificationSettingsState notificationSettings =
      NotificationSettingsState();
  int _notificationMutationCounter = 0;
  final Map<String, int> _notificationTargetVersions = {};
  bool _legacyNotificationMigrationRunning = false;

  final _eventController = StreamController<Json>.broadcast();
  Stream<Json> get events => _eventController.stream;

  /// Latest `VoiceCallUpdate` gateway event (DM/group call ringing state).
  final ValueNotifier<Json?> dmCall = ValueNotifier(null);

  void _setHost(String? h) {
    host = h;
    currentInstanceHost = h;
    final url = h == null || h == dawnchatHost ? dawnchatApiUrl : 'https://$h';
    api = PreviewGuardedApiClient(url, _blockedWhilePreviewing);
    final client = api;
    api.onInvalidSession = (token, _) =>
        _expireActiveToken(token, client: client);
  }

  /// Retires the active session only when the caller can prove that exact
  /// token was rejected. Requests and sockets from a torn-down account may
  /// finish after a switch, so neither is allowed to sign out its replacement.
  void _expireActiveToken(String? token, {ApiClient? client}) {
    if (client != null && !identical(api, client)) return;
    if (token == null || token != api.token) return;
    if (settings.activeSessionFor(host)?.token != token) return;
    // Stop the reconnect loop immediately, then revalidate inside the account
    // mutex: duplicate invalid responses must not sign out the fallback account
    // activated by the first expiry.
    final subjectClient = api;
    final subjectHost = host;
    _gateway.close();
    unawaited(
      _serializeAccountOperation(() async {
        if (!identical(api, subjectClient) || host != subjectHost) return;
        if (token != api.token) return;
        if (settings.activeSessionFor(host)?.token != token) return;
        await _logoutActive(expired: true);
      }),
    );
  }

  /// Serialised with the other account operations: an in-flight login,
  /// switch or logout must never interleave with a host change.
  Future<void> switchHost(String? h) => _serializeAccountOperation((() async {
    if (h == host) return;
    final previous = settings.activeSessionFor(host);
    final next = settings.activeSessionFor(h);
    if (previous?.scope != next?.scope) {
      cacheActiveSessionProfile();
      _syncTimer?.cancel();
      await settings.flushStorage();
      await beforeActiveAccountChange?.call(previous, next);
    }
    _teardown();
    _setHost(h);
    settings.openAccountScope(next?.scope);
    authState = AuthState.unknown;
    await init();
  }));

  /// Loads instance config and resumes the active stored session for this host.
  Future<void> init() async {
    // init is deliberately outside the account mutex (app startup calls it
    // before user interaction). Capture the host/client generation so a slow
    // config fetch from a host or account that has since been replaced cannot
    // bootstrap its stale session into the new client.
    final initHost = host;
    final initApi = api;
    final generation = _clientGeneration;
    bool current() =>
        identical(api, initApi) &&
        host == initHost &&
        generation == _clientGeneration;
    try {
      await initApi.fetchConfig();
    } catch (_) {
      if (!current()) return;
      connection = LinkState.offline;
      authState = AuthState.loggedOut;
      notifyListeners();
      return;
    }
    if (!current()) return;
    final session = settings.activeSessionFor(host);
    settings.openAccountScope(session?.scope);
    if (session != null && session.token.isNotEmpty) {
      _bootstrapSession(session);
    } else {
      authState = AuthState.loggedOut;
      notifyListeners();
    }
  }

  // ----- auth / account lifecycle -----

  Future<T> _serializeAccountOperation<T>(Future<T> Function() action) {
    final result = _accountMutex.then((_) => action());
    _accountMutex = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  static String _baseUrlForHost(String? h) =>
      h == null || h == dawnchatHost ? dawnchatApiUrl : 'https://$h';

  /// Revokes a session using that session's own token. Used for inactive
  /// account removal and for cleaning up a duplicate password login before the
  /// duplicate is rejected locally.
  Future<void> revokeAccountSession(AccountSession session) async {
    final client = ApiClient(_baseUrlForHost(session.host))
      ..token = session.token;
    await client.post('/auth/session/logout');
  }

  bool _loginContextCurrent(
    String? loginHost,
    ApiClient loginApi,
    int generation,
  ) =>
      identical(api, loginApi) &&
      host == loginHost &&
      generation == _clientGeneration;

  Future<void> _revokeInterruptedPasswordSession(
    String? loginHost,
    Json res,
  ) async {
    final token = res['token'];
    if (token is! String || token.isEmpty) return;
    try {
      await (ApiClient(
        _baseUrlForHost(loginHost),
      )..token = token).post('/auth/session/logout');
    } catch (_) {}
  }

  AccountAuthException _interruptedLogin() => const AccountAuthException(
    AccountAuthException.loginInterrupted,
    'The account or instance changed while signing in. Please try again.',
  );

  /// Returns null on success, or the MFA ticket map when a second factor is required.
  Future<Json?> login(String email, String password, {String? captcha}) async {
    final loginHost = host;
    final loginApi = api;
    final generation = _clientGeneration;
    final res = await loginApi.post('/auth/session/login', {
      'email': email,
      'password': password,
      'friendly_name': buildSessionFriendlyName(),
      'captcha': ?captcha,
    }) as Map;
    // Errors can arrive with a 2xx status — same guard as the Android
    // `parseLoginResponse` fix.
    final errType = res['type'] as String?;
    if (res['result'] == null && errType != null) {
      throw ApiException(403, errType, res);
    }
    switch (res['result']) {
      case 'Success':
        if (!_loginContextCurrent(loginHost, loginApi, generation)) {
          await _revokeInterruptedPasswordSession(
            loginHost,
            res.cast<String, dynamic>(),
          );
          throw _interruptedLogin();
        }
        await _completeLogin(
          res.cast<String, dynamic>(),
          loginHost: loginHost,
          loginApi: loginApi,
          loginGeneration: generation,
          revokeOnInterrupt: true,
        );
        return null;
      case 'MFA':
        return res.cast<String, dynamic>();
      case 'AccountBanned':
        throw ApiException(403, 'AccountBanned', {
          'message': 'Your account has been banned. Please check your email for more information.',
        });
      case 'Disabled':
        throw ApiException(403, 'AccountDisabled', {
          'message': 'This account is disabled. Please contact support.',
        });
      default:
        throw ApiException(403, 'AccountDisabled', res);
    }
  }

  Future<void> loginMfa(String ticket, Json response) async {
    final loginHost = host;
    final loginApi = api;
    final generation = _clientGeneration;
    final res = await loginApi.post('/auth/session/login', {
      'mfa_ticket': ticket,
      'mfa_response': response,
      'friendly_name': buildSessionFriendlyName(),
    }) as Map;
    if (!_loginContextCurrent(loginHost, loginApi, generation)) {
      await _revokeInterruptedPasswordSession(
        loginHost,
        res.cast<String, dynamic>(),
      );
      throw _interruptedLogin();
    }
    await _completeLogin(
      res.cast<String, dynamic>(),
      loginHost: loginHost,
      loginApi: loginApi,
      loginGeneration: generation,
      revokeOnInterrupt: true,
    );
  }

  Future<void> loginWithToken(String token) async {
    // Validate with a disposable client. Assigning the untested token to the
    // active ApiClient first would break the current session if validation
    // failed, and could leak one account's transport state into another.
    final loginHost = host;
    final loginApi = api;
    final generation = _clientGeneration;
    final probe = ApiClient(_baseUrlForHost(loginHost))..token = token;
    final me = await probe.get('/users/@me') as Map;
    if (!_loginContextCurrent(loginHost, loginApi, generation)) {
      // Unlike a password login this token was not created by us, so it must
      // not be revoked; only discard the now-misdirected local completion.
      throw _interruptedLogin();
    }
    await _completeLogin(
      {'token': token, '_id': '', 'user_id': me['_id']},
      allowExisting: true,
      loginHost: loginHost,
      loginApi: loginApi,
      loginGeneration: generation,
    );
  }

  /// Parsed impersonation state for the current host, or null when no valid
  /// impersonation marker exists. The marker is validated lazily: once the
  /// impersonated session leaves the account switcher (logout, revocation,
  /// manual removal) the marker is inert and never surfaces in the UI.
  ({String targetUserId, String adminUserId})? get impersonation {
    final marker = settings.impersonationMarker;
    if (marker.isEmpty) return null;
    final parts = marker.split('|');
    if (parts.length != 3) return null;
    if (parts[0] != AccountStorageKeys.hostKey(host)) return null;
    if (settings.sessionFor(host, parts[1]) == null) return null;
    return (targetUserId: parts[1], adminUserId: parts[2]);
  }

  /// Whether the ACTIVE session is an impersonated one — banner visibility.
  /// An admin who manually switches away mid-impersonation is no longer
  /// acting as the target, so the warning must disappear with the switch.
  bool get isImpersonating {
    final imp = impersonation;
    return imp != null && userId == imp.targetUserId;
  }

  /// Begins impersonating [targetUserId] with a freshly minted admin panel
  /// session [token]. The account model allows only one active session per
  /// host, so the admin's own session is stowed — kept in the switcher — to
  /// make room for the impersonated one; the marker records the return path.
  /// A failed token login clears the marker and reactivates the admin account
  /// so a half-started impersonation can strand neither the marker nor the
  /// user on the login screen.
  Future<void> impersonate(String targetUserId, String token) async {
    final adminId = userId;
    if (adminId == null) {
      throw const AccountAuthException(
        AccountAuthException.missingSession,
        'Not signed in.',
      );
    }
    if (isImpersonating) {
      // Chaining would record the impersonated account — not the real admin —
      // as the return path, so the way back would be lost entirely.
      throw StateError(
        'End the current impersonation before starting another.',
      );
    }
    await stowActiveAccount();
    settings.impersonationMarker =
        '${AccountStorageKeys.hostKey(host)}|$targetUserId|$adminId';
    try {
      await loginWithToken(token);
    } catch (_) {
      settings.impersonationMarker = '';
      try {
        await switchToAccount(host, adminId);
      } catch (_) {}
      rethrow;
    }
  }

  /// Returns from an impersonation to the admin's own account, revoking the
  /// impersonated session server-side and dropping it from the switcher.
  /// Re-impersonating is one click in the panel and audit-logged, so keeping
  /// a live token around after the return would only be a liability.
  Future<void> endImpersonation() async {
    final imp = impersonation;
    if (imp == null) return;
    final targetToken = settings.sessionFor(host, imp.targetUserId)?.token;
    final adminExists = settings.sessionFor(host, imp.adminUserId) != null;
    if (adminExists) {
      if (userId != imp.adminUserId) {
        await switchToAccount(host, imp.adminUserId);
      }
      // Revoke with a disposable client now that the admin session is active
      // again — revoking first would have killed the session underfoot.
      if (targetToken != null && targetToken.isNotEmpty) {
        try {
          await (ApiClient(
            _baseUrlForHost(host),
          )..token = targetToken).post('/auth/session/logout');
        } catch (_) {}
      }
      await settings.removeSession(host, imp.targetUserId);
      settings.impersonationMarker = '';
    } else {
      // The admin's own session is gone from this device, so there is nothing
      // to return to. Logging out revokes the impersonated token through the
      // normal path and lands on the login screen or another saved account.
      settings.impersonationMarker = '';
      await logout();
    }
  }

  Future<void> _completeLogin(
    Json res, {
    bool allowExisting = false,
    String? loginHost,
    ApiClient? loginApi,
    int? loginGeneration,
    bool revokeOnInterrupt = false,
  }) {
    final token = res['token'] as String?;
    final newUserId = res['user_id'] as String?;
    if (token == null || newUserId == null) {
      throw ApiException(403, 'InvalidSession', res);
    }
    // Serialized with switch/logout: session storage and the active account
    // must never be mutated while another account operation is in flight. The
    // context is revalidated inside the mutex as well; checking only before
    // enqueueing would miss a switch already ahead of this login in the queue.
    return _serializeAccountOperation(() async {
      if (loginApi != null &&
          loginGeneration != null &&
          !_loginContextCurrent(loginHost, loginApi, loginGeneration)) {
        if (revokeOnInterrupt) {
          await _revokeInterruptedPasswordSession(loginHost, res);
        }
        throw _interruptedLogin();
      }
      await _finishLogin(res, token, newUserId, allowExisting: allowExisting);
    });
  }

  Future<void> _finishLogin(
    Json res,
    String token,
    String newUserId, {
    required bool allowExisting,
  }) async {
    final previous = settings.activeSessionFor(host);
    final existing = settings.sessionFor(host, newUserId);
    if (existing != null && !allowExisting) {
      // The server session has already been created by the successful password
      // login. Revoke that fresh token before rejecting the duplicate so we do
      // not strand an invisible session server-side.
      try {
        await revokeAccountSession(
          AccountSession(
            scope: AccountScope.forHost(host, newUserId),
            token: token,
            sessionId: res['_id'] as String? ?? '',
          ),
        );
      } catch (_) {}
      throw const AccountAuthException(
        AccountAuthException.duplicateLogin,
        'That account is already saved on this device. Choose it from the account switcher instead.',
      );
    }

    final session = existing != null
        ? await settings.upsertSession(
            host,
            token,
            res['_id'] as String?,
            newUserId,
          )
        : await settings.addSession(
            host,
            token,
            res['_id'] as String?,
            newUserId,
          );
    // Token login can replace a different active account (upsertSession
    // allows it), and re-login can replace the token of the SAME account.
    // Either way the old session's push binding belongs to a token that is no
    // longer active, so drain pending writes and move the binding exactly as
    // an explicit switch would.
    if (previous != null &&
        (previous.scope != session.scope || previous.token != session.token)) {
      cacheActiveSessionProfile();
      _syncTimer?.cancel();
      await settings.flushStorage();
      await beforeActiveAccountChange?.call(previous, session);
    }
    _applyLimitTier(session.userId);
    _bootstrapSession(session);
  }

  void _applyLimitTier(String forUserId) {
    // Pick the correct limit tier: accounts younger than `new_user_hours`
    // get the restricted `new_user` limits, everyone else gets `default`.
    final cfg = api.config;
    if (cfg == null) return;
    final global =
        (cfg.limits['global'] as Map?)?.cast<String, dynamic>() ?? {};
    final hours = (global['new_user_hours'] as num?)?.toInt() ?? 72;
    final created = _ulidTime(forUserId);
    cfg.newUserAccount = DateTime.now().difference(created).inHours < hours;
  }

  /// ULID timestamp decoding (Crockford base32, first 10 chars).
  static DateTime _ulidTime(String id) {
    const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    if (id.length < 10) return DateTime.fromMillisecondsSinceEpoch(0);
    var ms = 0;
    for (final ch in id.substring(0, 10).split('')) {
      ms = ms * 32 + alphabet.indexOf(ch.toUpperCase());
    }
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Tears down the old account state and bootstraps a remembered session as
  /// a fresh client. This is intentionally the same path for login, switching
  /// and logout fallback so no account-specific collection survives.
  void _bootstrapSession(AccountSession session) {
    _teardown();
    api.token = session.token;
    userId = session.userId;
    sessionExpired = false;
    _applyLimitTier(session.userId);
    authState = AuthState.loggedIn;
    notifyListeners();
    unawaited(_connectGated(session.token, _clientGeneration));
  }

  /// The events service authenticates websocket tokens against the user
  /// profile, which does not exist until onboarding completes. Connecting
  /// before then yields a deterministic InvalidSession error frame on an
  /// otherwise perfectly valid session, and the backoff loop would spin on
  /// it for the entire onboarding flow. Probe the onboarding state first and
  /// defer realtime until the profile exists; the onboarding UI calls
  /// [connectRealtime] once `/onboard/complete` succeeds.
  Future<void> _connectGated(String token, int generation) async {
    var onboarding = false;
    try {
      final r = await api.get('/onboard/hello');
      onboarding = r is Map && r['onboarding'] == true;
    } catch (_) {
      // A transient probe failure must not strand realtime for normal
      // accounts: fall through to the plain connect, matching previous
      // behaviour. Genuinely dead sessions are still expired by the REST
      // hooks regardless of what happens here.
    }
    if (generation != _clientGeneration) return;
    if (token != api.token) return;
    if (onboarding) return;
    // The guarded connect keeps this race-free with the onboarding flow's
    // own connectRealtime() call when the probe is still in flight at the
    // moment `/onboard/complete` lands.
    connectRealtime();
  }

  /// Starts the events websocket if it is not already up. Called by the
  /// onboarding flow after `/onboard/complete` creates the user profile,
  /// which is the first moment the events service will accept the session.
  void connectRealtime() {
    if (connection == LinkState.connected ||
        connection == LinkState.connecting) {
      return;
    }
    _connect();
  }

  /// Drops the current socket attempt and reconnects immediately. Unlike
  /// [connectRealtime] this is not a no-op while a connection is in flight:
  /// the first connect to a filtered or blackholed network can sit in
  /// `connecting` for minutes with no underlying timeout, and the backoff
  /// loop's idle waits stretch to 15s — neither must be able to strand the
  /// user behind a manual retry that does nothing.
  void reconnectRealtime() {
    if (api.config == null || api.token == null) return;
    _gateway.close();
    _connect();
  }

  /// Caches the active user's label/avatar before the account becomes
  /// inactive. Inactive user objects are not reliably fetchable, so the
  /// switcher must not depend on live collections.
  void cacheActiveSessionProfile() {
    final uid = userId;
    if (uid == null || users[uid] == null) return;
    settings.cacheSessionProfile(
      host,
      uid,
      displayName: displayName(uid),
      avatarUrl: avatarUrl(uid, size: 128),
    );
  }

  /// Switches to another remembered account on the current host without
  /// passing through the logged-out router state.
  Future<void> switchAccount(String userId) =>
      _serializeAccountOperation((() async {
        final target = settings.sessionFor(host, userId);
        if (target == null) {
          throw const AccountAuthException(
            AccountAuthException.missingSession,
            'That account is no longer saved on this device.',
          );
        }
        if (settings.activeSessionFor(host)?.scope == target.scope &&
            this.userId == target.userId) {
          return;
        }
        final previous = settings.activeSessionFor(host);
        cacheActiveSessionProfile();
        _syncTimer?.cancel();
        await settings.flushStorage();
        switchingAccount = true;
        try {
          await beforeActiveAccountChange?.call(previous, target);
          await settings.activateSession(host, target.userId);
          _bootstrapSession(target);
        } finally {
          switchingAccount = false;
        }
      }));

  /// Switches to a remembered account which may belong to another instance.
  /// Unlike [switchHost], this chooses the target session before booting the
  /// host client, so tapping a notification does not briefly sign into whatever
  /// account happened to be active on that instance.
  Future<void> switchToAccount(String? targetHost, String userId) {
    if (targetHost == host) return switchAccount(userId);
    return _serializeAccountOperation((() async {
      final target = settings.sessionFor(targetHost, userId);
      if (target == null) {
        throw const AccountAuthException(
          AccountAuthException.missingSession,
          'That account is no longer saved on this device.',
        );
      }
      final previous = settings.activeSessionFor(host);
      cacheActiveSessionProfile();
      _syncTimer?.cancel();
      await settings.flushStorage();
      switchingAccount = true;
      try {
        await beforeActiveAccountChange?.call(previous, target);
        _teardown();
        _setHost(targetHost);
        await settings.activateSession(targetHost, target.userId);
        // A host client may not have fetched its instance configuration yet,
        // so use the normal init path rather than bootstrapping the socket
        // directly with an unconfigured ApiClient.
        await init();
      } finally {
        switchingAccount = false;
      }
    }));
  }

  /// Stows the active account locally and enters the logged-out flow so a
  /// different account can be added. This deliberately does not revoke the
  /// session server-side.
  Future<void> stowActiveAccount() => _serializeAccountOperation((() async {
    final active = settings.activeSessionFor(host);
    if (active == null) return;
    cacheActiveSessionProfile();
    _syncTimer?.cancel();
    await settings.flushStorage();
    await beforeActiveAccountChange?.call(active, null);
    settings.holdActiveSession(host);
    _teardown();
    authState = AuthState.loggedOut;
    notifyListeners();
  }));

  /// Removes a locally remembered account. Inactive accounts are revoked
  /// server-side best-effort; removing the active account is the normal
  /// logout path and therefore falls back to the next saved account if any.
  Future<void> removeAccount(String userId, {String? targetHost}) =>
      _serializeAccountOperation((() async {
        final removeHost = targetHost ?? host;
        final target = settings.sessionFor(removeHost, userId);
        if (target == null) return;
        final active = settings.activeSessionFor(host);
        if (removeHost == host && active?.scope == target.scope) {
          await _logoutActive();
          return;
        }
        // Unbind push while the session token is still valid; a stranded
        // subscription would keep delivering pushes for a removed account.
        try {
          await beforeAccountRemoved?.call(target);
        } catch (_) {}
        try {
          await revokeAccountSession(target);
        } catch (_) {}
        await settings.removeSession(removeHost, userId);
      }));

  /// Pending policy changes pushed by the server (`PolicyChange` event).
  /// The UI shows the review dialog and calls [acknowledgePolicies] on accept.
  List<Json>? policyChanges;

  Future<void> acknowledgePolicies() async {
    policyChanges = null;
    notifyListeners();
    // Backend route: POST /policy/acknowledge (no body).
    await api.post('/policy/acknowledge');
  }

  /// Set when the session ended unexpectedly (server `Logout` event or an
  /// `InvalidSession` API error) so the UI can show the signed-out notice.
  bool sessionExpired = false;

  Future<void> logout({bool expired = false}) =>
      _serializeAccountOperation(() => _logoutActive(expired: expired));

  Future<void> _logoutActive({bool expired = false}) async {
    final active = settings.activeSessionFor(host);
    if (active == null) {
      _teardown();
      sessionExpired = expired;
      authState = AuthState.loggedOut;
      notifyListeners();
      return;
    }
    final fallback = settings.inactiveSessionsFor(host).firstOrNull;
    _syncTimer?.cancel();
    await settings.flushStorage();
    await beforeActiveAccountChange?.call(active, fallback);
    try {
      await api.post('/auth/session/logout');
    } catch (_) {}

    // `removeSession` performs its in-memory auth-index mutation before its
    // first await. Start orphan cleanup, activate the fallback once its own
    // drained storage is ready, then await physical cleanup after booting.
    final removal = settings.removeSession(host, active.userId);
    if (fallback != null) {
      sessionExpired = false;
      await settings.activateSession(host, fallback.userId);
      _bootstrapSession(fallback);
    } else {
      sessionExpired = expired;
      _teardown();
      authState = AuthState.loggedOut;
      notifyListeners();
    }
    try {
      await removal;
    } catch (_) {}
  }

  /// Notifies listeners after in-place mutation of cached maps.
  void refresh() => notifyListeners();

  void _syncNotificationMuteTracker() {
    _notificationMuteTracker.sync(notificationSettings.activeMuteExpiries());
  }

  String _notificationTargetKey(String kind, String id) => '$kind:$id';

  int _bumpNotificationTarget(String kind, String id) {
    final version = ++_notificationMutationCounter;
    _notificationTargetVersions[_notificationTargetKey(kind, id)] = version;
    return version;
  }

  void _invalidateNotificationTargets() {
    _notificationMutationCounter++;
    _notificationTargetVersions.clear();
  }

  (String, String)? _notificationEventTarget(Json event) {
    final channel = event['channel'];
    if (channel is String && channel.isNotEmpty) {
      return ('channel', channel);
    }
    final server = event['server'];
    if (server is String && server.isNotEmpty) {
      return ('server', server);
    }
    return null;
  }

  void _notificationMutesExpired() {
    final affected = notificationSettings.sweepExpiredTargets();
    for (final (kind, id) in affected) {
      _bumpNotificationTarget(kind, id);
    }
    _syncNotificationMuteTracker();
    if (affected.isNotEmpty) {
      notifyListeners();
    }
  }

  void _teardown() {
    _clientGeneration++;
    _syncTimer?.cancel();
    _syncTimer = null;
    // Dirty sync keys remain parked in the producing account's scope inside
    // SettingsStore. The timer/token generation above prevents them from being
    // uploaded into the replacement account, and they resume when that account
    // becomes active again.
    _gwSub?.cancel();
    _gwSub = null;
    _gateway.close();
    _resumeToken = null;
    users.clear();
    servers.clear();
    channels.clear();
    members.clear();
    emojis.clear();
    messages.clear();
    typing.clear();
    unreads.clear();
    voiceStates.clear();
    notificationSettings.clear();
    fetchedMessages.clear();
    _fetching.clear();
    detached.clear();
    messageCacheTrimmed.clear();
    reachedConversationStart.clear();
    slowmodeUntil.clear();
    policyChanges = null;
    dmCall.value = null;
    _viewAs = null;
    _invalidateNotificationTargets();
    _syncNotificationMuteTracker();
    ready = false;
    userId = null;
    api.token = null;
    connection = LinkState.disconnected;
  }

  // ----- gateway -----

  void _connect() {
    final cfg = api.config;
    if (cfg == null || api.token == null) return;
    connection = LinkState.connecting;
    notifyListeners();
    _gwSub?.cancel();
    _gwSub = _gateway.events.listen(_onGateway);
    // Once any Ready field is requested, the gateway only sends the requested
    // fields. Keep the default payload explicit while opting into the
    // backend-synced notification settings extension.
    final readyFields = [
      'users',
      'servers',
      'channels',
      'members',
      'emojis',
      'voice_states',
      'policy_changes',
      'notification_settings',
    ].map((field) => 'ready=$field').join('&');
    _gateway.connect(
      buildGatewayUrl(cfg.ws, api.token!, readyFields, _resumeToken),
    );
  }

  /// Assembles the websocket connect URL. resumable=1 opts every connection
  /// of this client into zombie parking; legacy clients connecting without
  /// it never zombify and behave exactly as before, including zero zombie
  /// memory cost on the pod. The single-use resume token, when present,
  /// asks the server to replay what the dead previous socket missed instead
  /// of paying for a full Ready.
  @visibleForTesting
  static String buildGatewayUrl(
    String wsBase,
    String token,
    String readyFields,
    String? resumeToken,
  ) {
    final resume = resumeToken == null
        ? ''
        : '&resume=${Uri.encodeQueryComponent(resumeToken)}';
    return '$wsBase/?version=1&format=json&resumable=1'
        '&token=${Uri.encodeQueryComponent(token)}&$readyFields$resume';
  }

  @visibleForTesting
  void handleGatewayEventForTest(Json e) => _handle(e);

  @visibleForTesting
  Future<void> backfillAfterReconnectForTest() => _backfillAfterReconnect();

  void _onGateway(GatewayMessage m) {
    final generation = _clientGeneration;
    if (m.isOpen) return;
    if (m.closedReason != null) {
      if (generation != _clientGeneration) return;
      connection = LinkState.disconnected;
      notifyListeners();
      return;
    }
    final text = m.text;
    if (text == null) return;
    // Decode off the UI isolate for large frames, serialised so events
    // are still handled in arrival order. The generation is checked both
    // sides of the asynchronous decode: a torn-down socket's late frames must
    // never write into the next account's collections.
    _eventDecodeQueue = _eventDecodeQueue.then((_) async {
      if (generation != _clientGeneration) return;
      Json event;
      try {
        event = text.length > _eventDecodeThreshold
            ? await compute(_decodeEvent, text)
            : _decodeEvent(text);
      } catch (_) {
        return;
      }
      if (generation != _clientGeneration) return;
      _handle(event);
      if (generation == _clientGeneration) _eventController.add(event);
    });
  }

  void beginTyping(String channel) =>
      _gateway.send({'type': 'BeginTyping', 'channel': channel});
  void endTyping(String channel) =>
      _gateway.send({'type': 'EndTyping', 'channel': channel});

  void _handle(Json e) {
    switch (e['type']) {
      case 'Error':
        final data = e['data'];
        final errorType = data is Map ? data['type'] : data;
        if (errorType == 'InvalidSession') {
          // The events service rejects bad tokens with an Error frame rather
          // than a REST response. Without handling it here the socket layer
          // would reconnect forever with the same dead session.
          _expireActiveToken(api.token);
        }
      case 'Ready':
        // True when this Ready belongs to a reconnect within the same account
        // generation: the first Ready builds state from scratch, but every
        // later one means the event stream had a gap — any message published
        // while the socket was down never arrives, so loaded channels must be
        // backfilled from the server or they stay silently stale until the
        // user happens to reload them.
        final reconnected = ready;
        // A resumed Ready means the events pod still held this connection's
        // zombie and replayed everything the dead socket missed: the state
        // already in memory is current and must NOT be replaced wholesale.
        // The replayed events arriving right after this frame are ordinary
        // events handled by their normal cases.
        final resumed = e['resumed'] == true;
        final newResumeToken = e['resume_token'] as String?;
        if (newResumeToken != null) _resumeToken = newResumeToken;
        if (!resumed) {
          for (final u in (e['users'] as List? ?? [])) {
            users[u['_id']] = (u as Map).cast<String, dynamic>();
          }
          for (final s in (e['servers'] as List? ?? [])) {
            servers[s['_id']] = (s as Map).cast<String, dynamic>();
          }
          for (final c in (e['channels'] as List? ?? [])) {
            channels[c['_id']] = (c as Map).cast<String, dynamic>();
          }
          for (final m in (e['members'] as List? ?? [])) {
            final id = m['_id'] as Map;
            (members[id['server']] ??= {})[id['user']] = (m as Map)
                .cast<String, dynamic>();
          }
          for (final em in (e['emojis'] as List? ?? [])) {
            emojis[em['_id']] = (em as Map).cast<String, dynamic>();
          }
          for (final vs in (e['voice_states'] as List? ?? [])) {
            final m = (voiceStates[vs['id']] ??= {});
            for (final p in (vs['participants'] as List? ?? [])) {
              m[p['id']] = (p as Map).cast<String, dynamic>();
            }
          }
          notificationSettings.hydrate(e['notification_settings']);
          // Channels deleted or lost while this account was inactive never
          // produce a live ChannelDelete event; prune their restored drafts
          // at the authoritative Ready boundary instead of resurrecting them.
          settings.pruneDraftsMissingChannels?.call(
            (channelId) => channels.containsKey(channelId),
          );
          // Unacknowledged policy changes arrive in the Ready payload.
          final pendingPolicies = e['policy_changes'] as List?;
          if (pendingPolicies != null && pendingPolicies.isNotEmpty) {
            policyChanges = [
              for (final c in pendingPolicies)
                (c as Map).cast<String, dynamic>(),
            ];
          }
        }
        _invalidateNotificationTargets();
        _syncNotificationMuteTracker();
        final uid = userId;
        if (uid != null) {
          settings.markSessionValid(host, uid);
          cacheActiveSessionProfile();
        }
        ready = true;
        connection = LinkState.connected;
        _loadUnreads();
        _initialSync();
        _prefetchImages();
        if (reconnected) unawaited(_backfillAfterReconnect());
      case 'UserSettingsUpdate':
        for (final entry in ((e['update'] as Map?) ?? const {}).entries) {
          final v = entry.value;
          if (v is List && v.length >= 2) {
            settings.importSync(
              entry.key as String,
              (v[0] as num).toInt(),
              v[1] as String,
            );
          }
        }
      case 'NotificationSettingsUpdate':
        if (e['user'] != userId) {
          return;
        }
        final target = _notificationEventTarget(e);
        if (target == null) {
          return;
        }
        // Even a no-op event is authoritative for this target (it may be the
        // echo of a write whose HTTP response was lost), so it must disarm any
        // pending optimistic rollback before the state comparison below.
        _bumpNotificationTarget(target.$1, target.$2);
        if (!notificationSettings.applyUpdate(e)) {
          return;
        }
        _syncNotificationMuteTracker();
      case 'Message':
        final ch = e['channel'] as String;
        final list = messages[ch];
        if (list != null && !detached.contains(ch)) {
          final existingIdx = list.indexWhere((x) => x['_id'] == e['_id']);
          if (existingIdx >= 0) {
            final existing = list[existingIdx];
            final merged = <String, dynamic>{...existing, ...e};
            if (e['embeds'] == null && existing['embeds'] != null) {
              merged['embeds'] = existing['embeds'];
            }
            list[existingIdx] = merged;
          } else {
            var removedPending = false;
            if (e['nonce'] != null) {
              final before = list.length;
              list.removeWhere(
                (x) => x['nonce'] != null && x['nonce'] == e['nonce'],
              );
              removedPending = list.length != before;
            }
            if (!removedPending &&
                e['author'] != null &&
                e['author'] == userId) {
              final incomingAttachments =
                  (e['attachments'] as List?)?.length ?? 0;
              final incomingReplies = (e['replies'] as List?) ?? const [];
              final pendingIdx = list.indexWhere((x) {
                if (x['pending'] != true ||
                    x['author'] != userId ||
                    x['content'] != e['content'] ||
                    ((x['_attachments'] as List?)?.length ?? 0) !=
                        incomingAttachments) {
                  return false;
                }
                final pendingReplies = (x['replies'] as List?) ?? const [];
                if (pendingReplies.length != incomingReplies.length) {
                  return false;
                }
                for (var i = 0; i < pendingReplies.length; i++) {
                  if (pendingReplies[i] != incomingReplies[i]) return false;
                }
                return true;
              });
              if (pendingIdx >= 0) list.removeAt(pendingIdx);
            }
            list.add(e);
            _trimMessageCache(ch, list);
          }
        }
        final mid = e['_id'] as String;
        final previousLast = channels[ch]?['last_message_id'] as String?;
        final previousAck = unreads[ch]?['last_id'] as String?;
        channels[ch]?['last_message_id'] = mid;
        final own = e['author'] != null && e['author'] == userId;
        if (own) {
          // Own messages are read, but only advance a cursor that was at the
          // channel tip; otherwise older messages from others are marked read.
          if (previousAck != null && previousAck == previousLast) {
            _applyAck(ch, mid);
          }
        } else {
          _markUnread(ch, e);
        }
        typing[ch]?.remove(e['author']);
      case 'MessageUpdate':
        final list = messages[e['channel']];
        final i = list?.indexWhere((x) => x['_id'] == e['id']) ?? -1;
        if (i >= 0) {
          list![i] = {
            ...list[i],
            ...(e['data'] as Map).cast<String, dynamic>(),
          };
        }
      case 'MessageDelete':
        messages[e['channel']]?.removeWhere((x) => x['_id'] == e['id']);
      case 'MessageReact':
        _react(e, true);
      case 'MessageUnreact':
        _react(e, false);
      case 'ChannelCreate':
        channels[e['_id']] = e;
      case 'ChannelUpdate':
        final c = channels[e['id']];
        if (c != null) {
          final data = Map<String, dynamic>.of(
            (e['data'] as Map).cast<String, dynamic>(),
          );
          // role_permissions events carry only the edited role's entry, so a
          // shallow addAll would wipe every sibling role's cached overrides.
          // Merge one level deep: the per-role object is replaced wholesale
          // (it is the complete new sparse override map for that role), but
          // sibling roles survive. An empty object clears the role's entry.
          final rp = data.remove('role_permissions');
          if (rp is Map) {
            final existing =
                (c['role_permissions'] ??= <String, dynamic>{}) as Map;
            rp.forEach((roleId, overrides) {
              if (overrides is Map && overrides.isEmpty) {
                existing.remove(roleId);
              } else {
                existing[roleId] = overrides;
              }
            });
          }
          c.addAll(data);
          for (final k in (e['clear'] as List? ?? [])) {
            c.remove(_clearKey(k as String));
          }
        }
      case 'ChannelDelete':
        channels.remove(e['id']);
        settings.pruneChannelDraft?.call(e['id'] as String);
      case 'ChannelStartTyping':
        (typing[e['id']] ??= {}).add(e['user']);
      case 'ChannelStopTyping':
        typing[e['id']]?.remove(e['user']);
      case 'ChannelAck':
        if (e['user'] == userId) {
          _applyAck(e['id'] as String, e['message_id'] as String);
        }
      case 'VoiceCallUpdate':
        dmCall.value = e;
      case 'ServerCreate':
        servers[e['id']] = (e['server'] as Map).cast<String, dynamic>();
        for (final c in (e['channels'] as List? ?? [])) {
          channels[c['_id']] = (c as Map).cast<String, dynamic>();
        }
      case 'ServerUpdate':
        final s = servers[e['id']];
        if (s != null) {
          s.addAll((e['data'] as Map).cast<String, dynamic>());
          for (final k in (e['clear'] as List? ?? [])) {
            s.remove(_clearKey(k as String));
          }
        }
      case 'ServerDelete':
        servers.remove(e['id']);
        final gone = [
          for (final c in channels.values)
            if (c['server'] == e['id']) c['_id'] as String,
        ];
        channels.removeWhere((_, c) => c['server'] == e['id']);
        for (final id in gone) {
          settings.pruneChannelDraft?.call(id);
        }
        members.remove(e['id']);
        if (_viewAs?.serverId == e['id']) _viewAs = null;
      case 'ServerMemberJoin':
        loadMembers(e['id'] as String);
      case 'ServerMemberLeave':
        members[e['id']]?.remove(e['user']);
        if (e['user'] == userId && _viewAs?.serverId == e['id']) {
          _viewAs = null;
        }
      case 'UserUpdate':
        final u = users[e['id']];
        if (u != null) {
          u.addAll((e['data'] as Map).cast<String, dynamic>());
          for (final k in (e['clear'] as List? ?? [])) {
            u.remove(_clearKey(k as String));
          }
          if (e['id'] == userId) cacheActiveSessionProfile();
        }
      case 'UserRelationship':
        final u = (e['user'] as Map).cast<String, dynamic>();
        users[u['_id']] = {
          ...?users[u['_id']],
          ...u,
          'relationship': e['status'],
        };
      case 'VoiceChannelJoin':
        (voiceStates[e['id']] ??= {})[e['state']['id']] = (e['state'] as Map)
            .cast<String, dynamic>();
      case 'VoiceChannelLeave':
        voiceStates[e['id']]?.remove(e['user']);
      case 'UserVoiceStateUpdate':
        final st = voiceStates[e['channel_id']]?[e['id']];
        if (st != null) st.addAll((e['data'] as Map).cast<String, dynamic>());
      case 'VoiceChannelMove':
        voiceStates[e['from']]?.remove(e['user']);
        (voiceStates[e['to']] ??= {})[e['user']] = (e['state'] as Map)
            .cast<String, dynamic>();
      case 'ChannelGroupJoin':
        final rec = channels[e['id']]?['recipients'] as List?;
        if (rec != null && !rec.contains(e['user'])) rec.add(e['user']);
      case 'ChannelGroupLeave':
        (channels[e['id']]?['recipients'] as List?)?.remove(e['user']);
      case 'ServerMemberUpdate':
        final mid = e['id'] as Map;
        final mem = members[mid['server']]?[mid['user']];
        if (mem != null) {
          mem.addAll((e['data'] as Map).cast<String, dynamic>());
          for (final k in (e['clear'] as List? ?? [])) {
            mem.remove(_clearKey(k as String));
          }
        }
      case 'ServerRoleUpdate':
        final roles =
            (servers[e['id']]?['roles'] ??= <String, dynamic>{}) as Map;
        final role = (roles[e['role_id']] ??= <String, dynamic>{}) as Map;
        role.addAll((e['data'] as Map).cast<String, dynamic>());
      case 'ServerRoleDelete':
        (servers[e['id']]?['roles'] as Map?)?.remove(e['role_id']);
      case 'EmojiCreate':
        emojis[e['_id']] = e;
      case 'EmojiDelete':
        emojis.remove(e['id']);
      case 'MessageAppend':
        final list = messages[e['channel']];
        final i = list?.indexWhere((x) => x['_id'] == e['id']) ?? -1;
        if (i >= 0) {
          final emb = [
            ...(list![i]['embeds'] as List? ?? []),
            ...((e['append'] as Map?)?['embeds'] as List? ?? []),
          ];
          list[i] = {...list[i], 'embeds': emb};
        }
      case 'BulkMessageDelete':
        final ids = (e['ids'] as List).toSet();
        messages[e['channel']]?.removeWhere((x) => ids.contains(x['_id']));
      case 'Logout':
        logout(expired: true);
        return;
      case 'PolicyChange':
        policyChanges = [
          for (final c in (e['changes'] as List? ?? const []))
            (c as Map).cast<String, dynamic>(),
        ];
        notifyListeners();
        return;
    }
    notifyListeners();
  }

  String _clearKey(String k) => switch (k) {
    'Avatar' => 'avatar',
    'Icon' => 'icon',
    'Banner' => 'banner',
    'Description' => 'description',
    'StatusText' => 'status',
    'ProfileContent' => 'profile',
    'ProfileBackground' => 'profile',
    'DisplayName' => 'display_name',
    // Member voice-moderation fields are snake_case on the member row; the
    // default lowercase fallback would produce "canpublish"/"canreceive" and
    // silently never clear them, leaving a lifted server mute stuck locally.
    'CanPublish' => 'can_publish',
    'CanReceive' => 'can_receive',
    _ => k.toLowerCase(),
  };

  void _react(Json e, bool add) {
    final list = messages[e['channel_id']];
    final i = list?.indexWhere((x) => x['_id'] == e['id']) ?? -1;
    if (i < 0) return;
    final msg = Json.of(list![i]);
    final reactions = Json.of(
      (msg['reactions'] as Map?)?.cast<String, dynamic>() ?? {},
    );
    final users = List<String>.from(reactions[e['emoji_id']] as List? ?? []);
    if (add) {
      if (!users.contains(e['user_id'])) users.add(e['user_id']);
    } else {
      users.remove(e['user_id']);
    }
    if (users.isEmpty) {
      reactions.remove(e['emoji_id']);
    } else {
      reactions[e['emoji_id']] = users;
    }
    msg['reactions'] = reactions;
    list[i] = msg;
  }

  // ----- unreads -----

  /// Refetches the newest end of every loaded channel after a reconnect.
  /// NATS fanout is fire-and-forget: events published while this client was
  /// disconnected — OS sleep, network handoff, half-open TCP — are never
  /// replayed, so without this the gap only heals when the user manually
  /// reloads or restarts. Each page merges by id, so live events arriving
  /// during the walk cannot conflict with it.
  Future<void> _backfillAfterReconnect() async {
    final generation = _clientGeneration;
    final targets = <String, String>{};
    for (final entry in messages.entries) {
      final channel = entry.key;
      // Detached lists are intentionally non-contiguous windows (jumped or
      // scrolled away from live) — appending the newest end to them would
      // fabricate continuity that is not there.
      if (detached.contains(channel)) continue;
      String? newest;
      for (final m in entry.value) {
        if (m['pending'] == true || m['failed'] == true) continue;
        final id = m['_id'];
        if (id is! String) continue;
        if (newest == null || id.compareTo(newest) > 0) newest = id;
      }
      if (newest != null) targets[channel] = newest;
    }
    for (final target in targets.entries) {
      var cursor = target.value;
      // A disconnect can span more than one page of history; walk forward
      // until a short page proves the live edge was reached. The cap only
      // guards against pathological paging loops.
      for (var page = 0; page < 20; page++) {
        if (generation != _clientGeneration) return;
        List<Json> batch;
        try {
          batch = await loadMessages(target.key, after: cursor, limit: 50);
        } catch (_) {
          break;
        }
        if (batch.length < 50) break;
        final lastId = batch.last['_id'];
        if (lastId is! String || lastId.compareTo(cursor) <= 0) break;
        cursor = lastId;
      }
    }
  }

  Future<void> _loadUnreads() async {
    final generation = _clientGeneration;
    try {
      final res = await api.get('/sync/unreads') as List;
      if (generation != _clientGeneration) return;
      for (final u in res) {
        unreads[u['_id']['channel']] = (u as Map).cast<String, dynamic>();
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Records that [messageId] was read in [channel] by this account (on any
  /// device). Keeps the unread entry so `last_id` acts as a read cursor —
  /// deleting it would let a late-arriving Message event re-mark the channel
  /// unread (ChannelAck and Message travel on different topics, so their
  /// ordering is not guaranteed).
  void _applyAck(String channel, String messageId) {
    final u = unreads[channel] ??= {
      '_id': {'channel': channel, 'user': userId},
      'last_id': null,
      'mentions': <dynamic>[],
    };
    final seen = u['last_id'] as String?;
    if (seen != null && messageId.compareTo(seen) <= 0) return;
    u['last_id'] = messageId;
    u.remove('unread');
    final mentions = u['mentions'];
    if (mentions is List) {
      mentions.removeWhere((m) => m is String && m.compareTo(messageId) <= 0);
    }
  }

  void _markUnread(String ch, Json msg) {
    final mid = msg['_id'] as String;
    final u = unreads[ch] ??= {
      '_id': {'channel': ch, 'user': userId},
      'last_id': null,
      'mentions': <dynamic>[],
    };
    // Already read on another device — the ack cursor covers this message.
    final seen = u['last_id'] as String?;
    if (seen != null && mid.compareTo(seen) <= 0) return;
    // Mass mentions (@everyone/@here/@online) and role mentions never carry
    // the user in the mentions array, so the explicit-array check alone
    // dropped every mass ping for connected users — the server-side mention
    // rows are only rehydrated at Ready.
    final mentioned = messageMentionsUser(msg);
    u['unread'] = true;
    if (mentioned) {
      // Server-rehydrated entries can carry a null/absent mentions array —
      // the cast crashed in production (GlitchTip #3).
      var mentions = u['mentions'];
      if (mentions is! List) {
        mentions = <dynamic>[];
        u['mentions'] = mentions;
      }
      if (!mentions.contains(mid)) mentions.add(mid);
    }
  }

  String? notificationPreferenceFor(String kind, String id) =>
      notificationSettings.forTarget(kind, id)?.preference;

  DateTime? notificationMuteUntil(String kind, String id) {
    final setting = notificationSettings.forTarget(kind, id);
    if (setting == null || !setting.muteActive()) {
      return null;
    }
    return setting.muteExpiry;
  }

  bool isNotificationMuted(String kind, String id) {
    final setting = notificationSettings.forTarget(kind, id);
    if (setting == null) {
      return false;
    }
    return setting.muteActive() ||
        setting.preference == NotificationSetting.none;
  }

  bool isServerMuted(String serverId) =>
      isNotificationMuted('server', serverId);

  NotificationSetting? _effectiveNotificationSetting(String channel) {
    final direct = notificationSettings.channels[channel];
    if (direct != null) {
      return direct;
    }
    final server = channels[channel]?['server'] as String?;
    return server == null ? null : notificationSettings.servers[server];
  }

  bool isMuted(String channel) {
    if (!channels.containsKey(channel)) {
      return false;
    }
    final setting = _effectiveNotificationSetting(channel);
    if (setting == null) {
      return false;
    }
    // The None preference is this client's permanent mute — the
    // notification menu's "mute forever" action writes exactly that — so it
    // silences unread dots, mention badges and rings identically to a timed
    // mute. The backend already drops pushes for it server-side.
    return setting.muteActive() ||
        setting.preference == NotificationSetting.none;
  }

  /// Effective wire preference: AllMessages | Mentions | None.
  ///
  /// Cascade mirrors upstream's NotificationOptions.computeForChannel: a
  /// channel override wins, then the server override, then the type default —
  /// Mentions for server text channels, AllMessages for DMs, groups and saved
  /// messages (matching the backend, which pushes every DM/group message).
  String notifyLevel(String channel) {
    final preference = _effectiveNotificationSetting(channel)?.preference;
    if (preference != null) {
      return preference;
    }
    final type = channels[channel]?['channel_type'];
    if (type == 'DirectMessage' || type == 'Group' || type == 'SavedMessages') {
      return NotificationSetting.allMessages;
    }
    return NotificationSetting.mentions;
  }

  /// Whether a message counts as mentioning the signed-in user using the
  /// upstream semantics: direct user mentions, everyone/online flags, or a
  /// mentioned role assigned to the user's member object.
  bool messageMentionsUser(Json message) {
    final uid = userId;
    if (uid == null) {
      return false;
    }
    final flags = (message['flags'] as Map?) ?? const {};
    if (flags['com.dawnchat.flags.MentionsEveryone'] == true ||
        flags['com.dawnchat.flags.MentionsOnline'] == true) {
      return true;
    }
    if ((message['mentions'] as List?)?.contains(uid) ?? false) {
      return true;
    }
    final roleMentions = (message['role_mentions'] as List?) ?? const [];
    if (roleMentions.isEmpty) {
      return false;
    }
    final server = channels[message['channel']]?['server'] as String?;
    if (server == null) {
      return false;
    }
    final assigned =
        (members[server]?[uid]?['roles'] as List?)?.cast<String>() ??
        const <String>[];
    return roleMentions.any(assigned.contains);
  }

  /// Notification decision chain ported from upstream's NotificationsWorker:
  /// own messages, blocked authors, muted targets and the effective
  /// preference level, then the Busy/Focus presence suppressions.
  bool shouldNotifyForMessage(Json message) {
    final channel = message['channel'] as String?;
    if (channel == null || !channels.containsKey(channel)) {
      return false;
    }
    final author = message['author'];
    if (author != null && author == userId) {
      return false;
    }
    if (author is String && users[author]?['relationship'] == 'Blocked') {
      return false;
    }
    // Sender-opted silent messages never notify; the backend already skips
    // their push fanout, this covers the connected in-app path.
    final flags = (message['flags'] as Map?) ?? const {};
    if (flags['com.dawnchat.flags.SuppressNotifications'] == true) {
      return false;
    }
    if (isMuted(channel)) {
      return false;
    }
    final level = notifyLevel(channel);
    if (level == NotificationSetting.none) {
      return false;
    }
    final mentioned = messageMentionsUser(message);
    if (level == NotificationSetting.mentions && !mentioned) {
      return false;
    }
    final presence = me?['status']?['presence'];
    if (presence == 'Busy' || (presence == 'Focus' && !mentioned)) {
      return false;
    }
    return true;
  }

  Future<bool> updateNotificationSettings(
    String kind,
    String id, {
    String? preference,
    String? mutedUntil,
  }) async {
    if (kind != 'channel' && kind != 'server') {
      throw ArgumentError.value(kind, 'kind');
    }
    if (preference != null &&
        !NotificationSetting.validPreference(preference)) {
      throw ArgumentError.value(preference, 'preference');
    }
    if (preference == null && mutedUntil == null) {
      return false;
    }

    final previous = notificationSettings.forTarget(kind, id);
    final resolvedPreference =
        preference ?? previous?.preference ?? NotificationSetting.mentions;
    final resolvedMute = mutedUntil == null
        ? previous?.mutedUntil
        : mutedUntil.isEmpty
        ? null
        : mutedUntil;
    final changed = notificationSettings.setTarget(
      kind,
      id,
      resolvedPreference,
      resolvedMute,
    );
    final optimistic = notificationSettings.forTarget(kind, id);
    final version = _bumpNotificationTarget(kind, id);
    _syncNotificationMuteTracker();
    if (changed) {
      notifyListeners();
    }

    try {
      if (kind == 'server') {
        await api.setServerNotificationSettings(
          id,
          preference: preference,
          mutedUntil: mutedUntil,
        );
      } else {
        await api.setChannelNotificationSettings(
          id,
          preference: preference,
          mutedUntil: mutedUntil,
        );
      }
      return true;
    } catch (_) {
      final current = notificationSettings.forTarget(kind, id);
      if (_notificationTargetVersions[_notificationTargetKey(kind, id)] ==
              version &&
          current == optimistic) {
        final restored = notificationSettings.setEntry(kind, id, previous);
        if (restored) {
          _bumpNotificationTarget(kind, id);
        }
        _syncNotificationMuteTracker();
        if (restored) {
          notifyListeners();
        }
      }
      return false;
    }
  }

  Future<bool> setNotificationPreference(
    String kind,
    String id,
    String preference,
  ) => updateNotificationSettings(kind, id, preference: preference);

  Future<bool> setNotificationMuteUntil(
    String kind,
    String id,
    DateTime until,
  ) => updateNotificationSettings(
    kind,
    id,
    mutedUntil: until.toUtc().toIso8601String(),
  );

  Future<bool> clearNotificationMute(String kind, String id) =>
      updateNotificationSettings(kind, id, mutedUntil: '');

  bool isUnread(String channel) {
    final c = channels[channel];
    if (c == null || isMuted(channel)) return false;
    final last = c['last_message_id'] as String?;
    if (last == null) return false;
    final u = unreads[channel];
    if (u == null) return false;
    if (u['unread'] == true) return true;
    final seen = u['last_id'] as String?;
    return seen == null || seen.compareTo(last) < 0;
  }

  int mentionCount(String channel) => isUnread(channel)
      ? (unreads[channel]?['mentions'] as List?)?.length ?? 0
      : 0;

  /// Channels currently contributing an unread badge under catch-up triage
  /// semantics: direct conversations always count, server channels only when
  /// they pinged. Plain server chatter must never light badges — the sync API
  /// does not expose per-channel unread message counts, so desktop badges use
  /// this channel count as the non-mention unread count.
  int get unreadChannelCount => channels.values.where(isCatchUpTriage).length;

  /// Total mention badges across every unmuted channel.
  int get unreadMentionCount => channels.keys.fold<int>(
    0,
    (total, channel) => total + mentionCount(channel),
  );

  /// Whether a channel belongs in catch-up triage: direct conversations
  /// always do, server channels only when they actually pinged you. The
  /// home-page count and the catch-up deck must agree, so both filter
  /// through this single predicate.
  bool isCatchUpTriage(Map<String, dynamic> channel) {
    final id = channel['_id'] as String;
    if (!isUnread(id)) return false;
    final type = channel['channel_type'] as String?;
    if (type == 'DirectMessage' || type == 'Group') return true;
    return mentionCount(id) > 0;
  }

  /// Unread channels in catch-up triage, sorted mention-count first then
  /// most recent activity.
  List<Json> get catchUpChannels {
    final list = channels.values.where(isCatchUpTriage).toList();
    list.sort((a, b) {
      final aid = a['_id'] as String;
      final bid = b['_id'] as String;
      final mentions = mentionCount(bid).compareTo(mentionCount(aid));
      if (mentions != 0) return mentions;
      final am = (a['last_message_id'] as String?) ?? aid;
      final bm = (b['last_message_id'] as String?) ?? bid;
      return bm.compareTo(am);
    });
    return list;
  }

  Future<void> ack(String channel, String messageId) async {
    final generation = _clientGeneration;
    try {
      await api.put('/channels/$channel/ack/$messageId');
    } catch (_) {
      // Keep the local unread state — the server still considers it unread
      // and a later ack/sync will retry.
      return;
    }
    if (generation != _clientGeneration) return;
    // Only clear if no newer message arrived while the request was in flight.
    final last = channels[channel]?['last_message_id'] as String?;
    if (last == null || last.compareTo(messageId) <= 0) {
      _applyAck(channel, messageId);
      notifyListeners();
    }
  }

  // ----- data access -----

  Json? get me => users[userId];

  // ----- view-as-role preview -----

  RolePreviewState? _viewAs;

  /// Active role preview, if any. Only one server can be previewed at a time,
  /// matching stoat.js `Client.viewAs`.
  RolePreviewState? get viewAs => _viewAs;

  /// Calculate permissions in [serverId] as if the current member held only
  /// [roleIds]. Pass no server (or a null server id) to leave preview mode.
  void setViewAs([String? serverId, Iterable<String> roleIds = const []]) {
    final next = serverId == null ? null : RolePreviewState(serverId, roleIds);
    if (next == null && _viewAs == null) return;
    _viewAs = next;
    notifyListeners();
  }

  bool isPreviewingServer(String serverId) => _viewAs?.serverId == serverId;

  /// Null means no preview; an empty list means previewing with no roles.
  List<String>? previewRoleIdsFor(String serverId) =>
      isPreviewingServer(serverId) ? _viewAs!.roleIds : null;

  /// Servers are read-only for the entire duration of a role preview.
  bool serverReadOnly(String serverId) => isPreviewingServer(serverId);

  /// Owner grant-all access, suspended while that server is being previewed.
  bool hasOwnerPrivileges(String serverId) =>
      servers[serverId]?['owner'] == userId && !isPreviewingServer(serverId);

  /// Previewed roles present on the server, ordered lowest-to-highest priority
  /// like stoat.js `Server.previewRoles`.
  List<Json> previewRoles(String serverId) {
    final ids = previewRoleIdsFor(serverId);
    if (ids == null) return const [];
    final roles =
        (servers[serverId]?['roles'] as Map?)?.cast<String, dynamic>() ??
        const {};
    double rank(Json role) => ((role['rank'] as num?) ?? 0).toDouble();
    final out = [
      for (final id in ids)
        if (roles[id] is Map)
          {...(roles[id] as Map).cast<String, dynamic>(), '_id': id},
    ]..sort((a, b) => rank(b).compareTo(rank(a)));
    return out;
  }

  /// Lower is more powerful; the owner outranks everyone. This deliberately
  /// ignores any active preview and is used to decide what may be previewed.
  double realMemberRank(String? serverId, String? userId) {
    if (serverId == null) return double.infinity;
    if (servers[serverId]?['owner'] == userId) {
      return double.negativeInfinity;
    }
    final roles = memberRoles(serverId, userId);
    return roles.isEmpty
        ? double.infinity
        : ((roles.first['rank'] as num?) ?? 0).toDouble();
  }

  /// Whether the current user's real (non-preview) permissions allow them to
  /// preview [roleId], or everyone/default permissions when no role is given.
  bool canPreviewRole(String serverId, [String? roleId]) {
    final server = servers[serverId];
    final uid = userId;
    if (server == null || uid == null) return false;
    final member = members[serverId]?[uid];
    if (member == null) return false;

    final permissions = serverPermissions(
      server: server,
      member: member,
      userId: uid,
      privileged: me?['privileged'] == true,
    );
    if (!permissions.contains(Perm.manageRole)) return false;
    if (roleId == null) return true;

    final role = ((server['roles'] as Map?)?.cast<String, dynamic>())?[roleId];
    final rank = (role as Map?)?['rank'];
    if (rank is! num) return false;
    return rank.toDouble() > realMemberRank(serverId, uid);
  }

  /// Whether a channel remains visible under the active preview. Outside a
  /// preview every synced channel is visible exactly as before.
  bool channelVisible(String channelId) {
    final channel = channels[channelId];
    if (channel == null) return false;
    final serverId = channel['server'] as String?;
    if (serverId == null || !isPreviewingServer(serverId)) return true;
    return can(channelId, Perm.viewChannel);
  }

  bool _blockedWhilePreviewing(String method, String path, Object? body) {
    final preview = _viewAs;
    if (preview == null) return false;
    return rolePreviewBlocksRequest(
      method: method,
      path: path,
      serverId: preview.serverId,
      body: body,
      channelById: (id) => channels[id],
      emojiById: (id) => emojis[id],
    );
  }

  /// Server roles a member holds, highest ranked first.
  List<Json> memberRoles(String? serverId, String? userId) {
    if (serverId == null || userId == null) return const [];
    final roles =
        (servers[serverId]?['roles'] as Map?)?.cast<String, dynamic>() ??
        const {};
    final mine = ((members[serverId]?[userId]?['roles'] as List?) ?? const [])
        .cast<String>();
    final out =
        [
          for (final r in mine)
            if (roles[r] != null)
              {...(roles[r] as Map).cast<String, dynamic>(), '_id': r},
        ]..sort(
          (a, b) =>
              ((a['rank'] as num?) ?? 0).compareTo((b['rank'] as num?) ?? 0),
        );
    return out;
  }

  /// Lower is more powerful; the owner outranks everyone. For the current
  /// user this follows the previewed role hierarchy while a preview is active,
  /// matching stoat.js `ServerMember.ranking`.
  double memberRank(String? serverId, String? userId) {
    if (serverId == null) return double.infinity;
    if (userId == this.userId && isPreviewingServer(serverId)) {
      final preview = previewRoles(serverId);
      if (preview.isEmpty) return double.infinity;
      // previewRoles is lowest-to-highest priority, so the last entry is the
      // top previewed role.
      return ((preview.last['rank'] as num?) ?? 0).toDouble();
    }
    return realMemberRank(serverId, userId);
  }

  /// Whether [userId] ranks below the current user in [serverId].
  bool inferiorToMe(String serverId, String userId) =>
      memberRank(serverId, userId) > memberRank(serverId, this.userId);

  /// Whether the current user may move, edit, or delete [roleId].
  ///
  /// Roles exactly at the user's own highest rank are locked too: hierarchy
  /// management only reaches roles strictly below the user's own rank. The
  /// server owner outranks every role through [memberRank].
  bool canManageServerRole(String serverId, String roleId) {
    final role = ((servers[serverId]?['roles'] as Map?)
        ?.cast<String, dynamic>())?[roleId];
    // The owner outranks every role — including legacy/imported roles whose
    // rank is missing or non-numeric. The type guard below must not lock the
    // owner out of managing their own unranked roles. memberRank yields
    // negative infinity for the owner only outside an active role preview,
    // so previewed hierarchy behaviour is preserved.
    final uid = userId;
    final myRank = memberRank(serverId, uid);
    if (myRank == double.negativeInfinity) return true;
    final rank = (role as Map?)?['rank'];
    final numeric = rank is num
        ? rank.toDouble()
        : rank is String
        ? double.tryParse(rank)
        : null;
    if (numeric == null) return false;
    return numeric > myRank;
  }

  /// Server-level permission keys held by the current user.
  Set<String> serverPermissionKeys(String serverId) {
    final s = servers[serverId];
    final uid = userId;
    if (s == null || uid == null) return const {};
    return serverPermissions(
      server: s,
      member: members[serverId]?[uid],
      userId: uid,
      privileged: me?['privileged'] == true,
      previewRoleIds: previewRoleIdsFor(serverId),
    );
  }

  /// Permission keys held by the current user in [channelId].
  Set<String> channelPermissionKeys(String channelId) {
    final c = channels[channelId];
    final uid = userId;
    if (c == null || uid == null) return const {};
    final sid = c['server'] as String?;
    return channelPermissions(
      channel: c,
      server: sid == null ? null : servers[sid],
      member: sid == null ? null : members[sid]?[uid],
      userId: uid,
      privileged: me?['privileged'] == true,
      previewRoleIds: sid == null ? null : previewRoleIdsFor(sid),
    );
  }

  /// Server-level permission check for the current user (ignores channel overrides).
  /// An active preview substitutes the stand-in role set and suspends owner /
  /// privileged grant-all shortcuts inside [serverPermissions].
  bool canInServer(String serverId, String perm) {
    final s = servers[serverId];
    if (s == null || userId == null) return false;
    final p = serverPermissions(
      server: s,
      member: members[serverId]?[userId],
      userId: userId,
      privileged: me?['privileged'] == true,
      previewRoleIds: previewRoleIdsFor(serverId),
    );
    return p.contains(perm);
  }

  /// Colour of the member's highest-ranked coloured role.
  Color? roleColour(String? userId, String? serverId) {
    if (userId == null || serverId == null) return null;
    final roles = (servers[serverId]?['roles'] as Map?)
        ?.cast<String, dynamic>();
    final mine = ((members[serverId]?[userId]?['roles'] as List?) ?? const [])
        .cast<String>();
    if (roles == null || mine.isEmpty) return null;
    final ranked = mine.where((r) => roles[r]?['colour'] != null).toList()
      ..sort(
        (a, b) => ((roles[a]['rank'] as num?) ?? 0).compareTo(
          (roles[b]['rank'] as num?) ?? 0,
        ),
      );
    return ranked.isEmpty
        ? null
        : parseCssColour(roles[ranked.first]['colour'] as String?);
  }

  /// Server icon role (`iconRole`) of the member's top role, if any.
  Map<String, dynamic>? iconRole(String? userId, String? serverId) {
    if (userId == null || serverId == null) return null;
    final roles = (servers[serverId]?['roles'] as Map?)
        ?.cast<String, dynamic>();
    final mine = ((members[serverId]?[userId]?['roles'] as List?) ?? const [])
        .cast<String>();
    if (roles == null) return null;
    final withIcon = mine.where((r) => roles[r]?['icon'] != null).toList()
      ..sort(
        (a, b) => ((roles[a]['rank'] as num?) ?? 0).compareTo(
          (roles[b]['rank'] as num?) ?? 0,
        ),
      );
    return withIcon.isEmpty
        ? null
        : (roles[withIcon.first] as Map).cast<String, dynamic>();
  }

  /// Whether the current user holds a permission in a channel. In a server's
  /// role preview this is the permission of the stand-in member, not the real
  /// owner/privileged user.
  bool can(String channelId, String perm) {
    final c = channels[channelId];
    if (c == null || userId == null) return false;
    final sid = c['server'] as String?;
    final p = channelPermissions(
      channel: c,
      server: sid == null ? null : servers[sid],
      member: sid == null ? null : members[sid]?[userId],
      userId: userId!,
      privileged: me?['privileged'] == true,
      previewRoleIds: sid == null ? null : previewRoleIdsFor(sid),
    );
    return p.contains(perm);
  }

  /// Admin panel permissions of the current user as a wire key map.
  Map<String, dynamic> get adminPerms =>
      ((me?['admin_permissions'] as Map?) ?? const {}).cast<String, dynamic>();

  /// Whether the current user can see the admin panel at all.
  bool get isAdmin =>
      me?['privileged'] == true || adminPerms.values.any((v) => v == true);

  /// Admin permission keys (must match backend `models/permissions.go`).
  static const adminViewUsers = 'com.dawnchat.admin.ViewUsers';
  static const adminEditUsers = 'com.dawnchat.admin.EditUsers';
  static const adminBanUsers = 'com.dawnchat.admin.BanUsers';
  static const adminViewReports = 'com.dawnchat.admin.ViewReports';
  static const adminManageReports = 'com.dawnchat.admin.ManageReports';
  static const adminViewAudit = 'com.dawnchat.admin.ViewAudit';
  static const adminViewServers = 'com.dawnchat.admin.ViewServers';
  static const adminEditServers = 'com.dawnchat.admin.EditServers';
  static const adminBroadcast = 'com.dawnchat.admin.Broadcast';
  static const adminImpersonateUsers = 'com.dawnchat.admin.ImpersonateUsers';
  static const adminViewTickets = 'com.dawnchat.admin.ViewTickets';
  static const adminManageTickets = 'com.dawnchat.admin.ManageTickets';
  static const adminViewBots = 'com.dawnchat.admin.ViewBots';
  static const adminManageBots = 'com.dawnchat.admin.ManageBots';
  static const adminManageChangelogs = 'com.dawnchat.admin.ManageChangelogs';
  static const adminViewDiagnostics = 'com.dawnchat.admin.ViewDiagnostics';
  static const adminManageLegal = 'com.dawnchat.admin.ManageLegal';
  static const adminManageDiscover = 'com.dawnchat.admin.ManageDiscover';

  /// Whether the current user holds an admin panel permission.
  bool canAdmin(String perm) =>
      me?['privileged'] == true || adminPerms[perm] == true;

  bool canAny(String channelId, List<String> perms) =>
      perms.any((p) => can(channelId, p));

  /// Channels that support calls: voice-enabled text channels, legacy voice channels, DMs and groups.
  bool isVoice(Json c) =>
      c['voice'] != null ||
      c['channel_type'] == 'VoiceChannel' ||
      c['channel_type'] == 'DirectMessage' ||
      c['channel_type'] == 'Group';

  Json? user(String? id) => id == null ? null : users[id];

  /// Whether this user account has been deleted (the Deleted flag key, or the
  /// backend's "Deleted User {id}" placeholder username).
  bool isDeletedUser(Json? u) =>
      u != null &&
      (((u['flags'] as Map?) ?? const {})['com.dawnchat.flags.Deleted'] ==
              true ||
          '${u['username'] ?? ''}'.startsWith('Deleted User'));

  /// `username#discriminator` tag, or `Deleted User` for deleted accounts.
  String userTag(Json? u) => isDeletedUser(u)
      ? 'Deleted User'
      : '${u?['username'] ?? 'Unknown'}#${u?['discriminator'] ?? ''}';

  String displayName(String? id, {String? server}) {
    final u = users[id];
    if (u == null) return 'Unknown User';
    if (isDeletedUser(u)) return 'Deleted User';
    final m = server == null ? null : members[server]?[id];
    final nick = m?['nickname'] as String?;
    return nick ??
        (u['display_name'] as String?) ??
        (u['username'] as String? ?? 'Unknown');
  }

  String? avatarUrl(String? id, {double size = 64}) {
    if (id == null) return null;
    final u = users[id];
    // The default avatar only needs the user id — don't require the user
    // object to be synced, or unsynced users render as letter fallbacks.
    if (u == null) return api.defaultAvatar(id);
    return api.fileUrl(
          'avatars',
          u['avatar'] as Map?,
          width: (size * 3).round().clamp(128, 512),
        ) ??
        api.defaultAvatar(id);
  }

  List<Json> get serverList => [
    for (final id in ServerOrdering(settings).orderedServers(servers.keys))
      servers[id]!,
  ];

  ServerOrdering get ordering => ServerOrdering(settings);

  List<Json> channelsOfServer(String serverId) {
    final s = servers[serverId];
    final ids = (s?['channels'] as List?)?.cast<String>() ?? [];
    return ids
        .map((i) => channels[i])
        .whereType<Json>()
        // Upstream view-as semantics hide inaccessible channels rather than
        // rendering them locked. Keeping the filter here also removes their
        // unread/mention badges from the server rail and quick switcher.
        .where(
          (channel) =>
              !isPreviewingServer(serverId) ||
              channelVisible(channel['_id'] as String),
        )
        .toList();
  }

  List<Json> get dmList {
    final list = channels.values
        .where(
          (c) =>
              c['channel_type'] == 'DirectMessage' ||
              c['channel_type'] == 'Group',
        )
        .where((c) => c['active'] != false)
        .toList();
    list.sort((a, b) {
      final x = (a['last_message_id'] as String?) ?? a['_id'] as String;
      final y = (b['last_message_id'] as String?) ?? b['_id'] as String;
      return y.compareTo(x);
    });
    return list;
  }

  String channelName(Json c) {
    switch (c['channel_type']) {
      case 'SavedMessages':
        return 'Saved Notes';
      case 'DirectMessage':
        final other = (c['recipients'] as List).cast<String>().firstWhere(
          (r) => r != userId,
          orElse: () => userId ?? '',
        );
        return displayName(other);
      default:
        return (c['name'] as String?) ?? 'Unnamed';
    }
  }

  List<Json> get friends =>
      users.values.where((u) => u['relationship'] == 'Friend').toList();
  List<Json> get incomingRequests =>
      users.values.where((u) => u['relationship'] == 'Incoming').toList();
  List<Json> get outgoingRequests =>
      users.values.where((u) => u['relationship'] == 'Outgoing').toList();
  List<Json> get blocked =>
      users.values.where((u) => u['relationship'] == 'Blocked').toList();

  // ----- messages -----

  /// Messages fetched individually (reply targets) that are not part of a channel list.
  final Map<String, Json> fetchedMessages = {};
  final Set<String> _fetching = {};

  /// Channels whose loaded list does not reach the newest message.
  final Set<String> detached = {};

  /// Live message lists are a cache window, not an unbounded transcript.
  /// 250 leaves several 50-message pages around the viewport while bounding
  /// memory and duplicate-scan cost for channels left open in busy servers.
  static const messageCacheLimit = 250;

  /// Channels whose oldest cached messages were dropped by the live-cache
  /// bound. This is distinct from ordinary paging: a list that previously
  /// reached the conversation start no longer does once these rows drop.
  final Set<String> messageCacheTrimmed = {};

  /// Channels whose cache verifiably begins at the first message of the
  /// conversation — the inverse of [messageCacheTrimmed]. Set only on
  /// positive proof (a backwards or newest-first page returning fewer
  /// messages than requested) and cleared whenever the oldest cached rows
  /// are dropped or a fresh window replaces the list. List length is never
  /// a substitute: a small merged preview window (e.g. the catch-up deck's
  /// 5-message prefetch) must not read as a complete history.
  final Set<String> reachedConversationStart = {};

  void _trimMessageCache(String channel, List<Json> list) {
    final over = list.length - messageCacheLimit;
    if (over <= 0) return;
    list.removeRange(0, over);
    messageCacheTrimmed.add(channel);
    // The proof of conversation start dies with the rows it was about.
    reachedConversationStart.remove(channel);
  }

  Json? messageById(String channel, String id) {
    final list = messages[channel];
    if (list != null) {
      for (final m in list) {
        if (m['_id'] == id) return m;
      }
    }
    // LRU touch: keep recently used reply lookups alive under the cap.
    final hit = fetchedMessages.remove(id);
    if (hit == null) return null;
    fetchedMessages[id] = hit;
    return hit;
  }

  Future<void> fetchMessage(String channel, String id) async {
    if (fetchedMessages.containsKey(id) || !_fetching.add(id)) return;
    final generation = _clientGeneration;
    try {
      final m = (await api.get('/channels/$channel/messages/$id') as Map)
          .cast<String, dynamic>();
      if (generation != _clientGeneration) return;
      fetchedMessages[id] = m;
      if (fetchedMessages.length > 500) {
        fetchedMessages.remove(fetchedMessages.keys.first);
      }
      if (users[m['author']] == null) {
        try {
          await fetchUser(m['author'] as String);
        } catch (_) {}
      }
      if (generation == _clientGeneration) notifyListeners();
    } catch (_) {
    } finally {
      _fetching.remove(id);
    }
  }

  /// Loads a page of messages. [replace] swaps the list (used for jumps) instead of merging.
  Future<List<Json>> loadMessages(
    String channel, {
    String? before,
    String? after,
    String? nearby,
    int limit = 50,
    bool replace = false,
  }) async {
    final generation = _clientGeneration;
    final res = await api.get(
      '/channels/$channel/messages',
      query: {
        'limit': limit,
        'include_users': true,
        if (after != null) 'sort': 'Oldest',
        'after': ?after,
        'nearby': ?nearby,
        'before': ?before,
      },
    ) as Map;
    if (generation != _clientGeneration) return const [];
    final msgs = (res['messages'] as List)
        .cast<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
    for (final u in (res['users'] as List? ?? [])) {
      users[u['_id']] = {
        ...?users[u['_id']],
        ...(u as Map).cast<String, dynamic>(),
      };
    }
    for (final m in (res['members'] as List? ?? [])) {
      final id = m['_id'] as Map;
      (members[id['server']] ??= {})[id['user']] = (m as Map)
          .cast<String, dynamic>();
    }
    final list = messages[channel] ??= [];
    if (replace) {
      list.removeWhere((m) => m['pending'] != true && m['failed'] != true);
    }
    final ids = list.map((m) => m['_id']).toSet();
    list.addAll(msgs.where((m) => !ids.contains(m['_id'])));
    list.sort((a, b) => (a['_id'] as String).compareTo(b['_id'] as String));
    // History paging deliberately does not trim here: when the user moves
    // backwards, MessageList drops the newest end instead and marks the list
    // detached. The live-message bound below only applies to rows appended at
    // the newest end.
    // A replace starts a fresh contiguous window, and a short backwards page
    // proves the current oldest row is the conversation start. Either clears
    // the dropped-oldest-cache marker.
    if (replace || (before != null && msgs.length < limit)) {
      messageCacheTrimmed.remove(channel);
    }
    if (replace) {
      // A fresh window re-proves everything; a stale start proof from a
      // previous viewing session must not leak into it.
      reachedConversationStart.remove(channel);
    }
    // Positive proof of conversation start: a backwards page returning fewer
    // messages than requested means nothing older exists, and a short
    // newest-first page means the whole history fits inside the window. A
    // full page proves nothing either way, so partial windows merged by
    // small preview fetches (catch-up deck) can never masquerade as complete.
    if (msgs.length < limit &&
        (before != null || (after == null && nearby == null))) {
      reachedConversationStart.add(channel);
    }
    final last = channels[channel]?['last_message_id'];
    if (replace || nearby != null) {
      if (last == null || list.any((m) => m['_id'] == last)) {
        detached.remove(channel);
      } else {
        detached.add(channel);
      }
    } else if (after != null && msgs.length < limit) {
      detached.remove(channel);
    }
    notifyListeners();
    return msgs;
  }

  Future<void> sendMessage(
    String channel,
    String content, {
    List<String> attachments = const [],
    List<Json> replies = const [],
  }) async {
    final generation = _clientGeneration;
    final nonce = _nonce();
    final pending = <String, dynamic>{
      '_id': nonce,
      'nonce': nonce,
      'channel': channel,
      'author': userId,
      'content': content,
      'pending': true,
      '_attachments': attachments,
      '_replies': replies,
      if (replies.isNotEmpty) 'replies': replies.map((r) => r['id']).toList(),
    };
    final pendingList = messages[channel] ??= [];
    pendingList.add(pending);
    _trimMessageCache(channel, pendingList);
    notifyListeners();
    try {
      final res = await api.request(
        'POST',
        '/channels/$channel/messages',
        headers: {'Idempotency-Key': nonce},
        body: {
          'content': content,
          if (attachments.isNotEmpty) 'attachments': attachments,
          if (replies.isNotEmpty) 'replies': replies,
        },
      ) as Map;
      if (generation != _clientGeneration) return;
      final resMap = res.cast<String, dynamic>();
      final list = messages[channel]!;
      final pendingIdx = list.indexWhere((m) => m['nonce'] == nonce);
      final existingIdx = list.indexWhere((m) => m['_id'] == resMap['_id']);
      if (existingIdx >= 0) {
        final existing = list[existingIdx];
        final merged = <String, dynamic>{...resMap, ...existing};
        if (existing['embeds'] == null && resMap['embeds'] != null) {
          merged['embeds'] = resMap['embeds'];
        }
        list[existingIdx] = merged;
        if (pendingIdx >= 0 && pendingIdx != existingIdx) {
          list.removeAt(pendingIdx);
        }
      } else if (pendingIdx >= 0) {
        list[pendingIdx] = resMap;
      } else {
        list.add(resMap);
        _trimMessageCache(channel, list);
      }
      final slow = (channels[channel]?['slowmode'] as num?)?.toInt() ?? 0;
      if (slow > 0 && !can(channel, Perm.bypassSlowmode)) {
        slowmodeUntil[channel] = DateTime.now().add(Duration(seconds: slow));
      }
      notifyListeners();
    } catch (e) {
      if (generation == _clientGeneration) {
        if (e is ApiException &&
            e.status == 429 &&
            e.body is Map &&
            (e.body as Map)['retry_after'] is num) {
          slowmodeUntil[channel] = DateTime.now().add(
            Duration(
              milliseconds:
                  ((e.body as Map)['retry_after'] as num).toInt() * 1000,
            ),
          );
        }
        pending['failed'] = true;
        pending.remove('pending');
        notifyListeners();
      }
      rethrow;
    }
  }

  /// Slowmode cooldown end per channel (set locally after sends / 429 responses).
  final Map<String, DateTime> slowmodeUntil = {};

  Future<void> editMessage(String channel, String id, String content) =>
      api.patch('/channels/$channel/messages/$id', {'content': content});

  void discardMessage(String channel, String nonce) {
    messages[channel]?.removeWhere((m) => m['nonce'] == nonce);
    notifyListeners();
  }

  Future<void> retryMessage(String channel, Json failed) async {
    discardMessage(channel, failed['nonce'] as String);
    await sendMessage(
      channel,
      failed['content'] as String? ?? '',
      attachments:
          (failed['_attachments'] as List?)?.cast<String>() ?? const [],
      replies: (failed['_replies'] as List?)?.cast<Json>() ?? const [],
    );
  }

  Future<void> deleteMessage(String channel, String id) =>
      api.delete('/channels/$channel/messages/$id');

  Future<void> pinMessage(String channel, String id) =>
      api.post('/channels/$channel/messages/$id/pin');

  /// Searches a channel (query text or pinned) and merges returned users/members.
  Future<List<Json>> searchMessages(
    String channel, {
    String? query,
    bool pinned = false,
    String sort = 'Latest',
  }) async {
    final generation = _clientGeneration;
    final res = await api.post('/channels/$channel/search', {
      'query': ?query,
      if (pinned) 'pinned': true,
      'sort': sort,
      'limit': 50,
      'include_users': true,
    }) as Map;
    if (generation != _clientGeneration) return const [];
    for (final u in (res['users'] as List? ?? [])) {
      users[u['_id']] = {
        ...?users[u['_id']],
        ...(u as Map).cast<String, dynamic>(),
      };
    }
    for (final m in (res['members'] as List? ?? [])) {
      final id = m['_id'] as Map;
      (members[id['server']] ??= {})[id['user']] = (m as Map)
          .cast<String, dynamic>();
    }
    notifyListeners();
    return [
      for (final m in (res['messages'] as List))
        (m as Map).cast<String, dynamic>(),
    ];
  }

  Future<void> unpinMessage(String channel, String id) =>
      api.delete('/channels/$channel/messages/$id/pin');

  Future<void> clearReactions(String channel, String id) =>
      api.delete('/channels/$channel/messages/$id/reactions');

  /// Removes one emoji for every user (needs ManageMessages).
  Future<void> removeReactionForAll(
    String channel,
    String id,
    String emoji,
  ) => api.delete(
    '/channels/$channel/messages/$id/reactions/${Uri.encodeComponent(emoji)}?remove_all=true',
  );

  /// Marks a message and everything after it as unread.
  Future<void> markUnreadFrom(String channel, String id) async {
    final generation = _clientGeneration;
    final list = messages[channel] ?? const [];
    final i = list.indexWhere((m) => m['_id'] == id);
    final prev = i > 0 ? list[i - 1]['_id'] as String : null;
    unreads[channel] = {
      '_id': {'channel': channel, 'user': userId},
      'last_id': prev,
      'mentions': <dynamic>[],
    };
    notifyListeners();
    if (prev != null) {
      try {
        await api.put('/channels/$channel/ack/$prev');
        if (generation != _clientGeneration) return;
        unreads[channel]?['last_id'] = prev;
        notifyListeners();
      } catch (_) {}
    }
  }

  Future<void> react(String channel, String id, String emoji, bool add) => add
      ? api.put(
          '/channels/$channel/messages/$id/reactions/${Uri.encodeComponent(emoji)}',
        )
      : api.delete(
          '/channels/$channel/messages/$id/reactions/${Uri.encodeComponent(emoji)}',
        );

  // ----- servers / members / social -----

  Future<void> loadMembers(String serverId) async {
    final generation = _clientGeneration;
    final res = await api.get(
      '/servers/$serverId/members',
      query: {'exclude_offline': false},
    ) as Map;
    if (generation != _clientGeneration) return;
    final map = members[serverId] ??= {};
    for (final m in (res['members'] as List)) {
      map[(m['_id'] as Map)['user']] = (m as Map).cast<String, dynamic>();
    }
    for (final u in (res['users'] as List)) {
      users[u['_id']] = {
        ...?users[u['_id']],
        ...(u as Map).cast<String, dynamic>(),
      };
    }
    notifyListeners();
  }

  Future<Json> fetchUser(String id) async {
    final generation = _clientGeneration;
    final u = ((await api.get('/users/$id')) as Map).cast<String, dynamic>();
    if (generation != _clientGeneration) return u;
    users[id] = {...?users[id], ...u};
    notifyListeners();
    return u;
  }

  Future<Json> openDm(String userId) async {
    final generation = _clientGeneration;
    final c = ((await api.get('/users/$userId/dm')) as Map)
        .cast<String, dynamic>();
    if (generation != _clientGeneration) return c;
    channels[c['_id']] = c;
    notifyListeners();
    return c;
  }

  Future<void> addFriend(String username) async {
    await api.post('/users/friend', {'username': username});
  }

  Future<void> acceptFriend(String id) async {
    await api.put('/users/$id/friend');
  }

  Future<void> removeFriend(String id) async {
    await api.delete('/users/$id/friend');
  }

  Future<void> blockUser(String id) async {
    await api.put('/users/$id/block');
  }

  Future<void> unblockUser(String id) async {
    await api.delete('/users/$id/block');
  }

  Future<void> setStatus(
    String presence, {
    String? text,
    bool clearText = false,
  }) async {
    await api.patch('/users/@me', {
      'status': {'presence': presence, 'text': ?text},
      if (clearText) 'remove': ['StatusText'],
    });
  }

  Future<Json> joinInvite(String code) async {
    return ((await api.post('/invites/$code')) as Map).cast<String, dynamic>();
  }

  Future<Json> fetchInvite(String code) async =>
      ((await api.get('/invites/$code')) as Map).cast<String, dynamic>();

  Future<Json> createServer(String name) async => ((await api.post(
    '/servers/create',
    {'name': name, 'nonce': _nonce()},
  )) as Map).cast<String, dynamic>();

  Future<void> leaveServer(String id) async {
    await api.delete('/servers/$id');
  }

  Future<List<Json>> sessions() async =>
      ((await api.get('/auth/session/all')) as List)
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();

  /// Revokes an individual session. The backend requires a validated MFA
  /// ticket for this (same as revoke-all), passed as the x-mfa-ticket header.
  Future<void> revokeSession(String id, {String? mfaTicket}) async {
    await api.request(
      'DELETE',
      '/auth/session/$id',
      headers: {'x-mfa-ticket': ?mfaTicket},
    );
  }

  Future<void> revokeAllSessions() async {
    await api.delete('/auth/session/all');
  }

  Future<List<Json>> myBots() async {
    final generation = _clientGeneration;
    final res = await api.get('/bots/@me') as Map;
    if (generation != _clientGeneration) {
      return (res['bots'] as List)
          .map((b) => (b as Map).cast<String, dynamic>())
          .toList();
    }
    for (final u in (res['users'] as List)) {
      users[u['_id']] = (u as Map).cast<String, dynamic>();
    }
    return (res['bots'] as List)
        .map((b) => (b as Map).cast<String, dynamic>())
        .toList();
  }

  // ----- voice -----

  /// Requests a LiveKit token for the channel.
  Future<({String url, String token})> joinCall(
    String channel, {
    String? node,
  }) async {
    final res =
        await api.post('/channels/$channel/join_call', {'node': ?node}) as Map;
    return (url: res['url'] as String, token: res['token'] as String);
  }

  @override
  void dispose() {
    _clientGeneration++;
    _syncTimer?.cancel();
    _gwSub?.cancel();
    _gateway.close();
    _notificationMuteTracker.dispose();
    _eventController.close();
    super.dispose();
  }
}
