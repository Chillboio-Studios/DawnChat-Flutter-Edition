import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'src/api/client_store.dart';
import 'src/app.dart';
import 'src/core/device.dart';
import 'src/core/i18n.dart';
import 'src/core/image_cache.dart';
import 'src/core/memory_pressure.dart';
import 'src/desktop/desktop.dart';
import 'src/state/settings_store.dart';

const _sentryDsn =
    'https://044161ed6b4b4257aeb35aa1973bfd9f@glitchtip.services.chillboiocloud.org/3';

Future<void> main(List<String> args) async {
  if (kReleaseMode) {
    await SentryFlutter.init(
      (options) => options
        ..dsn = _sentryDsn
        ..tracesSampleRate = 0.01
        ..enableAutoSessionTracking = false
        ..beforeSend = (event, hint) {
          // media_kit 1.2.6 (latest, unfixed upstream) races its own
          // teardown: the video controller's widListener can seek while the
          // player is mid-dispose, throwing this assertion from library
          // internals. The widget is being destroyed either way, so there
          // is no user impact and nothing actionable — pure noise
          // (GlitchTip #8, 24x on Quest/Android).
          for (final exc in event.exceptions ?? const <SentryException>[]) {
            if (exc.type == 'AssertionError' &&
                (exc.value ?? '').contains('has been disposed')) {
              return null;
            }
          }
          return event;
        },
      appRunner: () => _run(args),
    );
    return;
  }
  await _run(args);
}

Future<void> _run(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache
    ..maximumSize = 1000
    ..maximumSizeBytes = 128 << 20;
  startImageJanitor();
  startMemoryPressureMonitor();
  if (kIsWeb) {
    usePathUrlStrategy();
    await BrowserContextMenu.disableContextMenu();
  }
  final settings = await SettingsStore.load();
  // Language pack and desktop integration both only need settings.
  await Future.wait<void>([
    detectDevice(),
    I18n.load(settings.lang),
    if (isDesktop)
      DesktopIntegration.init(
        settings,
        launchedAtStartup: args.contains('--autostart'),
        arguments: args,
      ),
  ]);
  final store = ClientStore(settings);
  if (isDesktop) DesktopIntegration.bindUnreadBadges(store);
  runApp(DawnChatApp(settings: settings, store: store));
  if (isDesktop) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DesktopIntegration.initDeferred();
    });
  }
}
