import 'dart:convert';

/// Identity of one stored account.
///
/// Flutter can connect to several instances (`/i/<host>`), so unlike the web
/// client an account is never keyed by user id alone. `hostKey` is the literal
/// instance host, or `default` for the primary DawnChat instance.
class AccountScope {
  const AccountScope({required this.hostKey, required this.userId});

  factory AccountScope.forHost(String? host, String userId) =>
      AccountScope(hostKey: AccountStorageKeys.hostKey(host), userId: userId);

  factory AccountScope.fromJson(Map<String, dynamic> json) => AccountScope(
    hostKey: json['host'] as String? ?? AccountStorageKeys.defaultHostKey,
    userId: json['userId'] as String? ?? '',
  );

  final String hostKey;
  final String userId;

  /// Null for the primary instance, matching `ClientStore.host`.
  String? get hostOrNull =>
      hostKey == AccountStorageKeys.defaultHostKey ? null : hostKey;

  String get stableKey => '$hostKey:$userId';

  Map<String, dynamic> toJson() => {'host': hostKey, 'userId': userId};

  @override
  bool operator ==(Object other) =>
      other is AccountScope &&
      other.hostKey == hostKey &&
      other.userId == userId;

  @override
  int get hashCode => Object.hash(hostKey, userId);

  @override
  String toString() => stableKey;
}

/// One locally remembered server session.
///
/// [cachedName] and [cachedAvatar] are deliberately stored with the session:
/// once an account is inactive its user object may be unavailable (or changed
/// by relationships/permissions), but the switcher still needs a stable label.
/// [valid] mirrors the upstream web auth store — a newly-added session is only
/// durable after its first successful gateway `Ready`.
class AccountSession {
  const AccountSession({
    required this.scope,
    required this.token,
    required this.sessionId,
    this.cachedName,
    this.cachedAvatar,
    this.valid = false,
  });

  factory AccountSession.fromJson(Map<String, dynamic> json) {
    final scopeJson = json['scope'];
    final scope = scopeJson is Map
        ? AccountScope.fromJson(scopeJson.cast<String, dynamic>())
        : AccountScope(
            hostKey:
                json['host'] as String? ?? AccountStorageKeys.defaultHostKey,
            userId: json['userId'] as String? ?? '',
          );
    return AccountSession(
      scope: scope,
      token: json['token'] as String? ?? '',
      sessionId: json['sessionId'] as String? ?? '',
      cachedName: json['cachedName'] as String?,
      cachedAvatar: json['cachedAvatar'] as String?,
      valid: json['valid'] == true,
    );
  }

  final AccountScope scope;
  final String token;
  final String sessionId;
  final String? cachedName;
  final String? cachedAvatar;
  final bool valid;

  String get hostKey => scope.hostKey;
  String? get host => scope.hostOrNull;
  String get userId => scope.userId;

  AccountSession copyWith({
    String? token,
    String? sessionId,
    String? cachedName,
    String? cachedAvatar,
    bool? valid,
    bool clearCachedName = false,
    bool clearCachedAvatar = false,
  }) => AccountSession(
    scope: scope,
    token: token ?? this.token,
    sessionId: sessionId ?? this.sessionId,
    cachedName: clearCachedName ? null : cachedName ?? this.cachedName,
    cachedAvatar: clearCachedAvatar
        ? null
        : cachedAvatar ?? this.cachedAvatar,
    valid: valid ?? this.valid,
  );

  Map<String, dynamic> toJson() => {
    'scope': scope.toJson(),
    'token': token,
    'sessionId': sessionId,
    if (cachedName != null) 'cachedName': cachedName,
    if (cachedAvatar != null) 'cachedAvatar': cachedAvatar,
    'valid': valid,
  };
}

/// Error thrown for impossible or duplicate multi-account auth operations.
class AccountAuthException implements Exception {
  const AccountAuthException(this.code, this.message);

  /// The active account must be stowed before adding another password login.
  static const activeSessionExists = 'save_fail';

  /// The same user is already remembered on this instance.
  static const duplicateLogin = 'dup_login';

  /// The requested account is not in local session storage.
  static const missingSession = 'missing_session';

  /// The account/host context changed while a login network request was in
  /// flight, so applying its response would authenticate the wrong context.
  static const loginInterrupted = 'login_interrupted';

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Account-aware persistence contract.
///
/// SettingsStore keeps device-global values in the legacy `dawnchat.state`
/// JSON document. Account-scoped logical keys are stored as individual
/// SharedPreferences entries below:
///
///   `dawnchat.account.<base64url(hostKey)>.<base64url(userId)>.<logical-key>`
///
/// Keeping the logical key suffix intact is intentional: callers continue to
/// use stable keys such as `layout.lastActivePath`, `sync.revision` or
/// `favourites.store`; only their physical storage location changes. Future
/// account-local features (notably persistent drafts and favourites
/// synchronisation) must either:
///
///   1. use `SettingsStore.raw` / `SettingsStore.setRaw` with a logical key
///      classified by [isAccountScopedKey] — preferred for normal JSON values;
///      or
///   2. when they need direct SharedPreferences access for large/binary-ish
///      values, build the physical key with [keyFor] and store the value as a
///      JSON string using the same contract.
///
/// Never invent an unclassified `SettingsStore` key. Add its prefix here first
/// so migration and orphan pruning cannot strand or leak it.
///
/// Scoping policy:
/// - account-scoped: server/channel layout and recents, folder/order state,
///   sync state, favourites, drafts, notification/mute state, push
///   subscription secrets, trusted-link decisions, most user preferences, and
///   per-user voice volumes/mutes;
/// - device-global: shell integration (`native.*`), theme/language/sound pack
///   choices, hardware device selections and voice processing defaults, and
///   all configurable keybinds (`keybinds.*`, explicitly including voice
///   keybinds);
/// - auth metadata is device-global because it is the index of all accounts.
///
/// Unknown keys default to device-global for backwards compatibility. This is
/// conservative for existing ad-hoc shell keys, but account-related features
/// must be added to the prefixes below rather than relying on the default.
abstract final class AccountStorageKeys {
  static const globalStateKey = 'dawnchat.state';
  static const defaultHostKey = 'default';
  static const accountPrefix = 'dawnchat.account.';

  static String hostKey(String? host) =>
      host == null || host.isEmpty ? defaultHostKey : host;

  static String _encode(String value) =>
      base64Url.encode(utf8.encode(value)).replaceAll('=', '');

  static String _decode(String encoded) {
    final padded = encoded.padRight((encoded.length + 3) & ~3, '=');
    return utf8.decode(base64Url.decode(padded));
  }

  static String prefixFor(AccountScope scope) =>
      '$accountPrefix${_encode(scope.hostKey)}.${_encode(scope.userId)}.';

  static String keyFor(AccountScope scope, String logicalKey) =>
      '${prefixFor(scope)}$logicalKey';

  /// Parses a physical account key. Returns null when it is not an account
  /// key or its scope segments are malformed. The returned string is the
  /// logical key suffix.
  static (AccountScope, String)? parse(String physicalKey) {
    if (!physicalKey.startsWith(accountPrefix)) return null;
    final rest = physicalKey.substring(accountPrefix.length);
    final firstDot = rest.indexOf('.');
    if (firstDot <= 0) return null;
    final secondDot = rest.indexOf('.', firstDot + 1);
    if (secondDot <= firstDot + 1 || secondDot == rest.length - 1) {
      return null;
    }
    try {
      final scope = AccountScope(
        hostKey: _decode(rest.substring(0, firstDot)),
        userId: _decode(rest.substring(firstDot + 1, secondDot)),
      );
      if (scope.userId.isEmpty) return null;
      return (scope, rest.substring(secondDot + 1));
    } catch (_) {
      return null;
    }
  }

  static const _accountExactKeys = <String>{
    'favourites.store',
    // The autopush endpoint and private key are account credentials even
    // though only the active account is bound at a time.
    'push.subscription',
    // Per-user voice mixer/session state is account-local. Hardware and
    // processing voice preferences intentionally remain device-global.
    'voice.deafen',
    'voice.micOn',
    'voice.inputMode',
    'voice.joinOnDoubleClick',
    'voice.pushToTalkReleaseDelay',
    'voice.screenShareMutes',
    'voice.screenShareVolumes',
    'voice.userMutes',
    'voice.userVolumes',
  };

  static const _accountPrefixes = <String>[
    'draft.',
    'drafts.',
    'favourites.',
    'folders.',
    'layout.',
    'linkSafety.',
    'mute.',
    'notif.',
    'notifications.',
    'ordering.',
    'settings.',
    'sync.',
  ];

  /// Whether [logicalKey] belongs to one account rather than the device.
  static bool isAccountScopedKey(String logicalKey) {
    // `nextPath` is transient auth-router state written while logged out, so
    // unlike the rest of layout state it must survive having no active account.
    if (logicalKey == 'layout.nextPath') return false;
    if (_accountExactKeys.contains(logicalKey)) return true;
    for (final prefix in _accountPrefixes) {
      if (logicalKey.startsWith(prefix)) return true;
    }
    return false;
  }
}
