import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../api/api_client.dart';
import '../api/client_store.dart';
import '../api/notification_settings.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../state/settings_store.dart';
import '../ui/widgets.dart';
import '../voice/voice_manager.dart';
import 'desktop_push.dart';
import 'web_push_stub.dart'
    if (dart.library.js_interop) 'web_push.dart'
    as web_push;

/// Firebase project values. These are public client identifiers (they ship
/// inside every released app), embedded per platform; `--dart-define`
/// overrides still take precedence when provided.
class FirebaseConfig {
  // Public values from the Firebase project `bunnyapidash`.
  static const _webApiKey = 'AIzaSyBpoLdJP74AEqkFKxRPCSwzndWZUJMe_P4';
  static const _webAppId = '1:108388488557:web:80807c668c938cf022b664';
  static const _iosApiKey = 'AIzaSyDtdHaysVRhq2Ig1dFYcyLVwT_3RpZttrY';
  static const _iosAppId = '1:108388488557:ios:a26772de09832ba122b664';
  static const _androidApiKey = 'AIzaSyAGHDcEk4KtGx_JIs6iGMN8tMlWZWudzZA';
  static const _androidAppId = '1:108388488557:android:89bc64dd10d6b01222b664';
  static const senderId = '108388488557';
  static const projectId = 'bunnyapidash';

  static String get _platform {
    if (kIsWeb) return 'WEB';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => 'IOS',
      TargetPlatform.android => 'ANDROID',
      _ => 'DESKTOP',
    };
  }

  static String _pick(String name, String fallback) {
    final v = String.fromEnvironment(name);
    return v.isNotEmpty ? v : fallback;
  }

  static String get apiKey => _pick(
    'FIREBASE_API_KEY_$_platform',
    _defaultApiKey.isNotEmpty ? _defaultApiKey : _pick('FIREBASE_API_KEY', ''),
  );
  static String get appId => _pick(
    'FIREBASE_APP_ID_$_platform',
    _defaultAppId.isNotEmpty ? _defaultAppId : _pick('FIREBASE_APP_ID', ''),
  );
  static String get messagingSenderId => _pick('FIREBASE_SENDER_ID', senderId);
  static String get _projectId => _pick('FIREBASE_PROJECT_ID', projectId);

  static String get _defaultApiKey => switch (_platform) {
    'WEB' => _webApiKey,
    'IOS' => _iosApiKey,
    'ANDROID' => _androidApiKey,
    _ => _androidApiKey,
  };
  static String get _defaultAppId => switch (_platform) {
    'WEB' => _webAppId,
    'IOS' => _iosAppId,
    'ANDROID' => _androidAppId,
    _ => _androidAppId,
  };

  static bool get configured => apiKey.isNotEmpty && appId.isNotEmpty;

  static FirebaseOptions get options => FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: messagingSenderId,
    projectId: _projectId,
  );
}

@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  // The OS displays notification payloads while the app is in the background.
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get _isApple =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS);
bool get _isDesktopPush =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

/// Push + local notifications for every platform:
/// Android: FCM, iOS/macOS: APNs token via Firebase, web: VAPID web push,
/// Windows/Linux: Web Push client (autopush) while the app runs in tray/background.
class PushService extends ChangeNotifier {
  PushService(this.store, this.settings);

  final ClientStore store;
  final SettingsStore settings;
  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  StreamSubscription<Json>? _events;
  StreamSubscription<dynamic>? _pushSub;
  StreamSubscription<String>? _tokenSub;
  bool _localReady = false;
  bool _firebaseReady = false;
  bool _started = false;
  bool appInForeground = true;
  SoundService? sounds;

  /// Wired by the app root after construction; used to suppress the
  /// incoming-call overlay for a call this device is already in.
  VoiceManager? voice;
  String? activeChannel;
  int _nid = 1;

  /// Pending incoming DM/group call (`VoiceCallUpdate` gateway event),
  /// shown as an accept/decline overlay. Null when no call is ringing.
  final ValueNotifier<Json?> incomingCall = ValueNotifier(null);
  Timer? _incomingCallTimeout;

  // Push bindings are platform-global resources even though their credentials
  // are account-specific. Every bind/unbind critical section is serialized;
  // otherwise a slow registration for the old account could finish after the
  // new account had already been bound.
  Future<void> _pushMutex = Future.value();
  int _bindingGeneration = 0;
  AccountSession? _boundSession;
  AccountSession? _bindingSession;
  final Map<String, Future<bool>> _activationFutures = {};
  final Set<String> _autoLoginScopes = {};

  Future<T> _enqueuePushOperation<T>(Future<T> Function() operation) {
    final result = _pushMutex.then((_) => operation());
    _pushMutex = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  ApiClient _apiForSession(AccountSession session) {
    final host = session.host;
    final client = ApiClient(
      host == null || host == dawnchatHost
          ? dawnchatApiUrl
          : 'https://$host',
    );
    client.token = session.token;
    return client;
  }

  bool _isCurrentBindingContext(
    AccountSession session,
    int generation,
  ) {
    final active = settings.activeSessionFor(session.host);
    return generation == _bindingGeneration &&
        active?.scope == session.scope &&
        active?.token == session.token;
  }

  bool get desktopSupported => true;

  Future<void> init() async {
    if (_started) return;
    _started = true;
    store.beforeActiveAccountChange = _beforeActiveAccountChange;
    store.beforeAccountRemoved = _onInactiveAccountRemoved;
    await _initLocal();
    _events = store.events.listen(_onGatewayEvent);
    store.addListener(_onStoreChanged);
    unawaited(_pruneWebWorkers());
    // The client may already have completed its first Ready event while local
    // notification initialization was in progress.
    _onStoreChanged();
  }

  void _onStoreChanged() {
    if (!store.ready || store.authState != AuthState.loggedIn) return;
    final session = settings.activeSessionFor(store.host);
    if (session == null || session.userId != store.userId) return;
    _afterLogin(session);
  }

  void _afterLogin(AccountSession session) {
    // Prompt/repair once per account per app run. Notification preference is
    // account-scoped, so one account opting out must not disable another.
    final firstRun = _autoLoginScopes.add(session.scope.stableKey);
    // Exactly one account may hold the platform binding at a time. Rapid
    // A→B→A switching deactivates A's binding, so whenever the bound or
    // in-flight session is not this one it must be (re)bound — not only on
    // the first activation of the app run.
    final bound = _bindingSession ?? _boundSession;
    if (bound?.scope == session.scope && bound?.token == session.token) return;
    final s = settings.pushNotifications;
    if (s == 'allowed' || (firstRun && s == 'default')) {
      unawaited(enablePush(requestPermission: firstRun && s == 'default'));
    }
  }

  Future<void> _pruneWebWorkers() async {
    if (!kIsWeb) return;
    try {
      await web_push.unsubscribeLegacyRootWorker();
      final validScopes = settings.accountSessions
          .map(
            (session) => web_push.registrationScope(
              session.hostKey,
              session.userId,
            ),
          )
          .toSet();
      await web_push.pruneRegistrations(validScopes);
    } catch (e) {
      debugPrint('Push worker cleanup failed: $e');
    }
  }

  Future<void> _initLocal() async {
    try {
      await _local.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          macOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
          linux: LinuxInitializationSettings(
            defaultActionName: 'Open DawnChat',
          ),
          windows: WindowsInitializationSettings(
            appName: 'DawnChat',
            appUserModelId: 'com.dawnchat.app',
            guid: 'c3f6b7e4-1d5a-4a39-9e2b-6d2b1f5a8c10',
          ),
        ),
      );
      _localReady = true;
    } catch (e) {
      debugPrint('Local notifications unavailable: $e');
    }
  }

  // ---- permission toggles used by the settings page ----

  Future<void> toggleDesktop(BuildContext context) async {
    if (settings.desktopNotifications != 'allowed') {
      if (await _requestLocalPermission()) {
        settings.desktopNotifications = 'allowed';
      } else {
        settings.desktopNotifications = 'denied';
        if (context.mounted) {
          showSnack(
            context,
            tr(
              'Failed to enable notifications. DawnChat does not have notification permission.',
            ),
          );
        }
      }
    } else {
      settings.desktopNotifications = 'denied';
    }
  }

  Future<void> togglePush(BuildContext context) async {
    if (settings.pushNotifications != 'allowed') {
      final ok = await enablePush(requestPermission: true);
      if (!ok && context.mounted) {
        showSnack(
          context,
          tr('Failed to enable push notifications. Please try again later.'),
        );
      }
    } else {
      await disablePush();
    }
  }

  Future<bool> _requestLocalPermission() async {
    if (kIsWeb) return web_push.requestPermission();
    if (_isAndroid) {
      return await _local
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission() ??
          true;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return await _local
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    }
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return await _local
              .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    }
    return true;
  }

  // ---- push subscription ----

  Future<bool> enablePush({bool requestPermission = false}) {
    final session = settings.activeSessionFor(store.host);
    if (session == null || session.userId != store.userId) {
      return Future.value(false);
    }
    // Include the token: replacing the session of the SAME account still
    // invalidates the old binding, so its in-flight activation must not be
    // reused as the new token's activation.
    final key = '${session.scope.stableKey}\n${session.token}';
    final existing = _activationFutures[key];
    if (existing != null) return existing;

    final generation = _bindingGeneration;
    late final Future<bool> activation;
    activation = _enqueuePushOperation(
      () => _enablePushForSession(
        session,
        generation,
        requestPermission: requestPermission,
      ),
    ).whenComplete(() {
      if (identical(_activationFutures[key], activation)) {
        _activationFutures.remove(key);
      }
    });
    _activationFutures[key] = activation;
    return activation;
  }

  Future<bool> _enablePushForSession(
    AccountSession session,
    int generation, {
    required bool requestPermission,
  }) async {
    bool current() => _isCurrentBindingContext(session, generation);
    if (!current()) return false;
    _bindingSession = session;
    try {
      if (requestPermission && !await _requestLocalPermission()) {
        if (current()) settings.pushNotifications = 'denied';
        return false;
      }
      if (!current()) return false;
      if (settings.desktopNotifications == 'default') {
        settings.desktopNotifications = 'allowed';
      }

      final api = _apiForSession(session);
      if (kIsWeb) {
        final vapid = store.api.config?.vapid ?? '';
        final sub = await web_push.subscribe(
          vapid,
          session.hostKey,
          session.userId,
        );
        if (!current()) return false;
        if (sub == null) throw 'Web push is not supported in this browser';
        await api.post('/push/subscribe', sub);
      } else if (_isAndroid || _isApple) {
        await _enableFirebase(session, api, current);
      } else if (_isDesktopPush) {
        await _enableDesktopPush(session, api, current);
      }
      if (!current()) return false;
      settings.pushNotifications = 'allowed';
      _boundSession = session;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Push registration failed: $e');
      if (current()) {
        settings.pushNotifications = 'default';
        notifyListeners();
      }
      return false;
    } finally {
      if (identical(_bindingSession, session)) _bindingSession = null;
    }
  }

  /// User-initiated disable. Unlike account switching this deliberately
  /// changes the account-scoped preference to `denied`.
  Future<void> disablePush() async {
    final session = settings.activeSessionFor(store.host);
    settings.pushNotifications = 'denied';
    await _deactivateAccountBinding(session ?? _bindingSession ?? _boundSession);
    notifyListeners();
  }

  /// ClientStore hook used for switching, stowing and logout. It removes the
  /// platform/backend binding without touching `settings.pushNotifications`;
  /// the target account's own preference decides whether a new binding is
  /// created after its first Ready.
  Future<void> _beforeActiveAccountChange(
    AccountSession? previous,
    AccountSession? next,
  ) async {
    // A ringing call overlay belongs to the outgoing account; the new
    // account's gateway will push its own VoiceCallUpdate if one is live.
    clearIncomingCall();
    await _deactivateAccountBinding(
      previous ?? _bindingSession ?? _boundSession,
    );
  }

  /// ClientStore hook for removing an INACTIVE remembered account. Unlike
  /// full deactivation this must not cancel the active account's Firebase /
  /// desktop listeners — it only drops the removed account's server-side
  /// subscription and, on web, its scoped service worker.
  Future<void> _onInactiveAccountRemoved(AccountSession session) async {
    // Invalidate any in-flight binding belonging to the removed account.
    if (_bindingSession?.scope == session.scope) _bindingGeneration++;
    await _enqueuePushOperation(() async {
      if (kIsWeb) {
        try {
          await web_push.unsubscribe(session.hostKey, session.userId);
        } catch (_) {}
      }
      try {
        await _apiForSession(session).post('/push/unsubscribe');
      } catch (e) {
        debugPrint('Push unsubscribe failed for removed ${session.scope}: $e');
      }
      if (_boundSession?.scope == session.scope) _boundSession = null;
      if (_bindingSession?.scope == session.scope) _bindingSession = null;
      _autoLoginScopes.remove(session.scope.stableKey);
    });
  }

  Future<void> _deactivateAccountBinding(AccountSession? session) {
    // Increment before entering the queue so registrations already in flight
    // become stale even while they hold the push mutex.
    _bindingGeneration++;
    return _enqueuePushOperation(() => _deactivateAccountBindingLocked(session));
  }

  Future<void> _deactivateAccountBindingLocked(AccountSession? session) async {
    await _tokenSub?.cancel();
    _tokenSub = null;
    await _pushSub?.cancel();
    _pushSub = null;

    if (_isDesktopPush) {
      try {
        await pushStop();
      } catch (_) {}
    }
    if (kIsWeb && session != null) {
      try {
        await web_push.unsubscribe(session.hostKey, session.userId);
      } catch (_) {}
    }

    // Mobile push has no browser/worker object to unregister locally, so the
    // server-side session unbind is the only effective deactivation. Use a
    // token snapshot rather than `store.api`: by the time switching finishes
    // that client already belongs to the next account.
    if (session != null) {
      try {
        await _apiForSession(session).post('/push/unsubscribe');
      } catch (e) {
        debugPrint('Push unsubscribe failed for ${session.scope}: $e');
      }
    }

    if (session == null || _boundSession?.scope == session.scope) {
      _boundSession = null;
    }
    if (session == null || _bindingSession?.scope == session.scope) {
      _bindingSession = null;
    }
  }

  Future<void> _enableFirebase(
    AccountSession session,
    ApiClient api,
    bool Function() current,
  ) async {
    if (!FirebaseConfig.configured) {
      throw 'Firebase is not configured (FIREBASE_* dart-defines)';
    }
    if (!_firebaseReady) {
      await Firebase.initializeApp(options: FirebaseConfig.options);
      FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
      FirebaseMessaging.onMessage.listen((m) {
        final n = m.notification;
        if (n != null && !appInForeground) {
          _show(
            n.title ?? 'DawnChat',
            n.body ?? '',
            payload: m.data['url'] as String?,
          );
        }
      });
      _firebaseReady = true;
    }
    final fm = FirebaseMessaging.instance;
    await fm.requestPermission();

    Future<void> registerLocked(String token, String endpoint) {
      if (!current()) return Future.value();
      return api.post(
        '/push/subscribe',
        {'endpoint': endpoint, 'p256dh': '', 'auth': token},
      );
    }

    if (_isAndroid) {
      // The register()/onRegistered FID model requires manifest/plist
      // opt-ins and a coordinated backend pushd migration - out of scope.
      // ignore: deprecated_member_use
      final token = await fm.getToken();
      if (!current()) return;
      if (token == null) throw 'No FCM token available';
      await registerLocked(token, 'fcm');
      await _tokenSub?.cancel();
      // ignore: deprecated_member_use - paired with getToken above.
      _tokenSub = fm.onTokenRefresh.listen((t) {
        if (!current() || settings.pushNotifications != 'allowed') return;
        // Refresh callbacks are outside the activation critical section, so
        // serialize them explicitly. The generation check is repeated after
        // any old account operation ahead of us in the queue has finished.
        unawaited(
          _enqueuePushOperation(() async {
            if (current()) await registerLocked(t, 'fcm');
          }),
        );
      });
    } else {
      final apns = await fm.getAPNSToken();
      if (!current()) return;
      if (apns == null) throw 'No APNs token available';
      await registerLocked(apns, 'apn');
    }
  }

  Future<void> _enableDesktopPush(
    AccountSession session,
    ApiClient api,
    bool Function() current,
  ) async {
    final vapid = store.api.config?.vapid ?? '';
    PushSubscription? saved;
    final raw = settings.savedPush;
    if (raw != null) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        saved = PushSubscription(
          endpoint: m['endpoint'] as String,
          p256Dh: m['p256dh'] as String,
          auth: m['auth'] as String,
          privateKey: m['private_key'] as String,
          uaid: m['uaid'] as String,
          channelId: m['channel_id'] as String,
        );
      } catch (_) {}
    }

    final done = Completer<void>();
    var initialRegistration = true;

    Future<void> registerLocked(PushSubscription subscription) async {
      if (!current()) return;
      // `savedPush` is account-scoped. The current() check includes both the
      // binding generation and token snapshot, so these secrets cannot be
      // written into the next account even when this callback completes late.
      settings.savedPush = jsonEncode({
        'endpoint': subscription.endpoint,
        'p256dh': subscription.p256Dh,
        'auth': subscription.auth,
        'private_key': subscription.privateKey,
        'uaid': subscription.uaid,
        'channel_id': subscription.channelId,
      });
      await api.post('/push/subscribe', {
        'endpoint': subscription.endpoint,
        'p256dh': subscription.p256Dh,
        'auth': subscription.auth,
      });
    }

    await _pushSub?.cancel();
    _pushSub = pushStart(vapidKey: vapid, saved: saved).listen((e) {
      switch (e) {
        case PushEventRegistered(:final subscription):
          if (initialRegistration) {
            // The first registration happens while `_enablePushForSession`
            // already owns the push mutex, so it must not re-enter that queue.
            initialRegistration = false;
            unawaited(
              registerLocked(subscription)
                  .then((_) {
                    if (!done.isCompleted) done.complete();
                  })
                  .catchError((Object err) {
                    if (!done.isCompleted) done.completeError(err);
                  }),
            );
          } else {
            unawaited(
              _enqueuePushOperation(() async {
                if (current()) await registerLocked(subscription);
              }),
            );
          }
        case PushEventNotification(:final payload):
          if (current()) _showFromPayload(payload);
        case PushEventClosed():
          break;
      }
    });

    try {
      await done.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      await _pushSub?.cancel();
      _pushSub = null;
      rethrow;
    }
  }

  // ---- showing notifications ----

  void _showFromPayload(String json) {
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      final message = (m['message'] as Map?)?.cast<String, dynamic>();
      final ch = m['channel'] as Map<String, dynamic>?;
      if (message != null && message['channel'] is String) {
        if (!store.shouldNotifyForMessage(message)) {
          return;
        }
      } else {
        // Production web-push payloads are size-trimmed and may omit the
        // message object. They still carry the channel id as `tag`, which is
        // enough to enforce the two absolute suppressions (mute / None);
        // mention-only evaluation needs the full message and is left to the
        // gateway path where that object is available.
        final channelId =
            (ch?['_id'] as String?) ??
            (m['tag'] is String && (m['tag'] as String).isNotEmpty
                ? m['tag'] as String
                : null);
        if (channelId != null &&
            (store.isMuted(channelId) ||
                store.notifyLevel(channelId) == NotificationSetting.none)) {
          return;
        }
      }
      final title =
          (m['title'] as String?) ??
          (ch == null
              ? 'DawnChat'
              : ch['channel_type'] == 'DirectMessage'
              ? ((m['author'] as String?) ?? 'DawnChat')
              : '${m['author']} in ${ch['name']}');
      _show(title, (m['body'] ?? '') as String, payload: m['url'] as String?);
    } catch (_) {
      _show('DawnChat', json);
    }
  }

  void clearIncomingCall({bool playStop = true}) {
    _incomingCallTimeout?.cancel();
    _incomingCallTimeout = null;
    if (incomingCall.value != null) {
      incomingCall.value = null;
      if (playStop) sounds?.stop();
    }
  }

  void _onGatewayEvent(Json e) {
    if (e['type'] == 'VoiceCallUpdate') {
      final callChannel = e['channel_id'] as String? ?? '';
      if (e['ended'] == true) {
        if (incomingCall.value?['channel_id'] == callChannel) {
          clearIncomingCall();
        }
        return;
      }
      if (e['initiator_id'] == store.userId) return;
      final channel = store.channels[callChannel];
      if (channel == null) return;
      final type = channel['channel_type'] as String?;
      if (type != 'DirectMessage' && type != 'Group') return;
      // Already participating in this call — on this device (including a
      // join still connecting, before the echo lands) or joined from
      // another device, which the synced voice state covers. Ringing the
      // overlay then would offer an answer to a call already answered.
      final voiceManager = voice;
      if ((voiceManager != null &&
              voiceManager.inCall &&
              voiceManager.channelId == callChannel) ||
          store.voiceStates[callChannel]?[store.userId] != null) {
        return;
      }
      if (store.isMuted(callChannel)) return;
      final recipients =
          (channel['recipients'] as List?)?.cast<String>() ?? const [];
      if (!recipients.contains(store.userId)) return;

      // In-app incoming call UI (port of the Android incoming-call flow).
      incomingCall.value = e;
      _incomingCallTimeout?.cancel();
      _incomingCallTimeout = Timer(const Duration(seconds: 45), () {
        clearIncomingCall();
      });
      sounds?.play('ringtoneIncoming', force: true, loop: true);

      if (settings.desktopNotifications != 'allowed') return;
      if (appInForeground && activeChannel == callChannel) return;
      final caller = store.displayName(
        e['initiator_id'] as String?,
        server: channel['server'] as String?,
      );
      _show(
        tr('Incoming call'),
        '$caller ${tr('is calling you')}',
        payload: '/channel/${e['channel_id']}',
      );
      return;
    }
    if (e['type'] != 'Message') return;
    if (settings.desktopNotifications != 'allowed') return;
    final channel = e['channel'] as String;
    if (appInForeground && activeChannel == channel) return;
    final c = store.channels[channel];
    if (c == null) return;
    if (!store.shouldNotifyForMessage(e)) return;
    final isServer = c['channel_type'] == 'TextChannel';
    final author = store.displayName(
      e['author'] as String?,
      server: c['server'] as String?,
    );
    final title = isServer ? '$author (#${c['name']})' : author;
    sounds?.play('message');
    _show(
      title,
      (e['content'] as String?) ?? 'Sent an attachment',
      payload: '/channel/$channel',
    );
  }

  Future<void> _show(String title, String body, {String? payload}) async {
    if (kIsWeb) {
      web_push.showLocal(title, body);
      return;
    }
    if (!_localReady) return;
    try {
      await _local.show(
        id: _nid++ & 0x7fffffff,
        title: title,
        body: body,
        payload: payload,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'messages',
            'Messages',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(),
          macOS: DarwinNotificationDetails(),
          linux: LinuxNotificationDetails(),
          windows: WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('Showing notification failed: $e');
    }
  }

  @override
  void dispose() {
    _bindingGeneration++;
    _incomingCallTimeout?.cancel();
    _events?.cancel();
    _pushSub?.cancel();
    _tokenSub?.cancel();
    if (identical(store.beforeActiveAccountChange, _beforeActiveAccountChange)) {
      store.beforeActiveAccountChange = null;
    }
    if (identical(store.beforeAccountRemoved, _onInactiveAccountRemoved)) {
      store.beforeAccountRemoved = null;
    }
    store.removeListener(_onStoreChanged);
    super.dispose();
  }
}
