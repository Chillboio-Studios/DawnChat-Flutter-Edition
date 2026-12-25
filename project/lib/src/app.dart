import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'api/client_store.dart';
import 'core/desktop_wrapper.dart';
import 'core/i18n.dart';
import 'core/image_cache.dart';
import 'core/links.dart';
import 'core/updater.dart';
import 'desktop/desktop.dart';
import 'push/push_service.dart';
import 'push/realtime_keepalive.dart';
import 'router.dart';
import 'state/settings_store.dart';
import 'state/account_draft_store.dart';
import 'state/draft_store.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';
import 'ui/font_scale.dart';
import 'ui/incoming_call_overlay.dart';
import 'ui/widgets.dart';
import 'voice/voice_manager.dart';

class DawnChatApp extends StatefulWidget {
  const DawnChatApp({super.key, required this.settings, required this.store});
  final SettingsStore settings;
  final ClientStore store;

  @override
  State<DawnChatApp> createState() => _DawnChatAppState();
}

class _DawnChatAppState extends State<DawnChatApp> with WidgetsBindingObserver {
  late final _router = buildRouter(widget.store, widget.settings);
  late final _sounds = SoundService(widget.settings);
  late final _voice = VoiceManager(widget.store, widget.settings, _sounds);
  late final _push = PushService(widget.store, widget.settings);
  late final _drafts = AccountDraftStore(widget.settings);
  late final _updater = DesktopUpdater();
  StreamSubscription<Uri>? _linkSub;
  StreamSubscription<Uri>? _forwardedLinkSub;
  int? _lastClientGeneration;
  bool _launchAccountIdentityHandled = false;

  /// True when running inside the legacy Electron desktop wrapper — those
  /// users get the "outdated" screen instead of the app.
  final bool _legacyWrapper = isLegacyDesktopWrapper();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.settings.addListener(_syncLanguage);
    _lastClientGeneration = widget.store.clientGeneration;
    widget.store.addListener(_handleClientLifecycleChange);
    widget.store.init();
    _push.sounds = _sounds;
    _push.voice = _voice;
    _push.init();
    _syncRealtimeKeepalive();
    _updater.startBackgroundChecks();
    _listenForLinks();
  }

  /// Warm-start deep links (Android intent filters, desktop URL schemes).
  /// Cold-start links are delivered by the engine as the initial route.
  void _listenForLinks() {
    if (kIsWeb) return;
    void route(Uri uri) {
      var path = uri.path;
      if (path.isEmpty) path = '/';
      final target = '$path${uri.hasQuery ? '?${uri.query}' : ''}';
      // Only in-app paths; external URLs are ignored.
      if (target.startsWith('/')) _router.go(target);
    }

    _linkSub = AppLinks().uriLinkStream.listen(route);
    // Desktop single-instance forwarding: a second process launched through
    // a deep link hands its argv to the primary instance, which re-emits any
    // link-looking arguments here.
    _forwardedLinkSub = DesktopIntegration.forwardedLinks.stream.listen(route);
  }

  /// Drives the Android realtime foreground service from session, settings
  /// and visibility state. The service only runs while the app is actually
  /// backgrounded: a foreground app needs no help staying alive, Android 15
  /// caps dataSync service runtime at 6h per rolling day (budget best spent
  /// on background time), and users should never see the ongoing
  /// notification while they are looking at the app itself. Idempotent and
  /// cheap — safe to call on every store or settings notification.
  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;

  void _syncRealtimeKeepalive() {
    final backgrounded =
        _lifecycleState == AppLifecycleState.paused ||
        _lifecycleState == AppLifecycleState.hidden ||
        _lifecycleState == AppLifecycleState.detached;
    RealtimeKeepalive.instance.sync(
      widget.store.ready && widget.settings.realtimeKeepalive && backgrounded,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleState = state;
    _syncRealtimeKeepalive();
    _push.appInForeground = state == AppLifecycleState.resumed;
    // Backgrounded apps get killed first under memory pressure — release
    // the byte caches proactively; they warm back up on resume.
    if (state != AppLifecycleState.resumed) {
      collectGarbage();
      _backgroundedAt ??= DateTime.now();
      return;
    }
    // Mobile OSes suspend or freeze sockets within seconds of backgrounding —
    // some aggressively even while the app is foreground-active — and a frozen
    // socket blackholes every realtime event without ever reporting its death.
    // Past half a minute in background the connection is statistically dead,
    // so reconnect now instead of waiting up to two ping intervals for the
    // pong watchdog; the reconnect-Ready then backfills the missed messages.
    final backgroundedAt = _backgroundedAt;
    _backgroundedAt = null;
    if (backgroundedAt != null &&
        DateTime.now().difference(backgroundedAt) >
            const Duration(seconds: 30)) {
      widget.store.reconnectRealtime();
    }
  }

  /// Fired by the engine on Android `onTrimMemory` / iOS memory warnings.
  /// Releases the byte caches and decoded images — both are re-fetchable,
  /// so this is cheap insurance against the OS killing the process.
  @override
  void didHaveMemoryPressure() {
    collectGarbage();
    PaintingBinding.instance.imageCache.clear();
  }

  void _handleClientLifecycleChange() {
    _syncRealtimeKeepalive();
    _switchToNotificationAccountIfNeeded();
    final generation = widget.store.clientGeneration;
    if (generation == _lastClientGeneration) return;
    _lastClientGeneration = generation;
    // LiveKit participants and DM call state are bound to the account/session
    // that created them. The client store cannot know about these runtime
    // services, so the app root drops them whenever the client is torn down.
    if (_voice.inCall) unawaited(_voice.disconnect(playSound: false));
    _push.clearIncomingCall(playStop: false);
  }

  DateTime? _backgroundedAt;

  /// Web push payloads do not identify their recipient account. The account-
  /// scoped service worker therefore opens the target URL with
  /// `#uid=<user>&host=<hostKey>`. Consume that marker once the initial auth
  /// restore has completed; doing it earlier would race the normal init path.
  void _switchToNotificationAccountIfNeeded() {
    if (_launchAccountIdentityHandled ||
        widget.store.authState == AuthState.unknown) {
      return;
    }
    _launchAccountIdentityHandled = true;

    final fragment = Uri.base.fragment;
    if (fragment.isEmpty) return;
    String? userId;
    String? hostKey;
    for (final part in fragment.split('&')) {
      if (part.startsWith('uid=')) {
        userId = Uri.decodeComponent(part.substring(4));
      } else if (part.startsWith('host=')) {
        hostKey = Uri.decodeComponent(part.substring(5));
      }
    }
    if (userId == null || userId.isEmpty) return;

    final targetHost =
        hostKey == null ||
            hostKey == AccountStorageKeys.defaultHostKey ||
            hostKey == dawnchatHost
        ? null
        : hostKey;
    final target = widget.settings.sessionFor(targetHost, userId);
    if (target == null) return;
    final activeOnTarget = widget.settings.activeSessionFor(targetHost);
    if (widget.store.host == targetHost &&
        activeOnTarget?.userId == userId) {
      return;
    }

    unawaited(
      widget.store.switchToAccount(targetHost, userId).catchError((Object e) {
        debugPrint('Could not switch to notification account: $e');
      }),
    );
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    _forwardedLinkSub?.cancel();
    widget.store.removeListener(_handleClientLifecycleChange);
    widget.settings.removeListener(_syncLanguage);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncLanguage() {
    _syncRealtimeKeepalive();
    if (widget.settings.lang != I18n.code) I18n.load(widget.settings.lang);
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: widget.settings),
        ChangeNotifierProvider.value(value: widget.store),
        Provider.value(value: _sounds),
        ChangeNotifierProvider.value(value: _voice),
        ChangeNotifierProvider.value(value: _push),
        ChangeNotifierProvider<DraftStore>.value(value: _drafts),
        ChangeNotifierProvider<DesktopUpdater>.value(value: _updater),
      ],
      child: Selector<SettingsStore, (ThemeSignature, bool)>(
        selector: (context, s) => (
          themeSignatureOf(s, MediaQuery.platformBrightnessOf(context)),
          appLanguageIsRtl(s.lang),
        ),
        builder: (context, selected, _) {
          final (sig, rtl) = selected;
          final theme = buildTheme(widget.settings, sig.platformBrightness);
          if (_legacyWrapper) {
            return MaterialApp(
              title: 'DawnChat',
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: const _LegacyWrapperScreen(),
            );
          }
          return ValueListenableBuilder<int>(
            valueListenable: I18n.revision,
            builder: (context, rev, _) => MaterialApp.router(
              key: ValueKey(rev),
              title: 'DawnChat',
              debugShowCheckedModeBanner: false,
              theme: theme,
              routerConfig: _router,
              builder: (context, child) => Directionality(
                textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                child: Shortcuts(
                  shortcuts: const {
                    SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
                  },
                  child: Actions(
                    actions: {
                      DismissIntent: CallbackAction<DismissIntent>(
                        onInvoke: (_) {
                          final nav = Navigator.maybeOf(context);
                          nav?.maybePop();
                          return null;
                        },
                      ),
                    },
                    child: Titlebar(
                      child: Stack(
                        children: [
                          FontScale(
                            child: child ?? const SizedBox.shrink(),
                          ),
                          IncomingCallOverlay(router: _router),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

bool appLanguageIsRtl(String code) =>
    const {'ar', 'fa', 'ckb', 'ur'}.contains(code);

/// Shown instead of the app when running inside the legacy Electron
/// desktop wrapper — those installs must be replaced by the Flutter build.
class _LegacyWrapperScreen extends StatelessWidget {
  const _LegacyWrapperScreen();

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Wordmark(width: 180),
                const SizedBox(height: Gap.xl),
                Text(
                  tr('DawnChat is outdated!'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: Gap.md),
                Text(
                  tr(
                    'Please uninstall the current version of DawnChat and download the latest build below.',
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: Gap.xl),
                FilledButton.icon(
                  onPressed: () => openUrl(desktopDownloadUrl),
                  icon: const Icon(Icons.download_outlined),
                  label: Text(tr('Download latest build')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
