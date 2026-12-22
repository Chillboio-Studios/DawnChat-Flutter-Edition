import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/core/image_cache.dart';
import 'package:dawnchat/src/push/push_service.dart';
import 'package:dawnchat/src/router.dart';
import 'package:dawnchat/src/state/draft_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:dawnchat/src/voice/voice_manager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Serves canned discover directory payloads; everything else 404s, which
/// the page never requests because it only fetches the active directory.
class _FakeDiscoverApi extends ApiClient {
  _FakeDiscoverApi() : super('https://fake.invalid');

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async {
    if (path.startsWith('/discover/servers')) {
      return {
        'popular_tags': ['community', 'gaming', 'official'],
        'servers': [
          {
            '_id': 'S1',
            'name': 'Chillboio Studios LLC',
            'description':
                'The official community server for Chillboio Studios — '
                'development updates, sneak peeks and support.',
            'tags': ['community', 'official'],
            'members': 14,
            'activity': 'high',
            'featured_new': true,
            'flags': {'com.dawnchat.flags.Official': true},
          },
          {
            '_id': 'S2',
            'name': 'A server with no media and a somewhat long name',
            'description': 'No icon, no banner, no tags, no activity.',
            'tags': <String>[],
            'members': 3,
            'activity': 'no',
          },
          {
            '_id': 'S3',
            'name': 'Quiet Corner',
            'description': 'A small place.',
            'tags': ['gaming'],
            'members': 128,
            'activity': 'low',
            'flags': {'com.dawnchat.flags.Verified': true},
          },
        ],
      };
    }
    if (path.startsWith('/discover/bots')) {
      return {'bots': <dynamic>[], 'popular_tags': <String>[]};
    }
    throw ApiException(404, 'NotFound');
  }
}

Future<void> _shot(
  WidgetTester tester,
  Size size,
  String name,
) async {
  SharedPreferences.setMockInitialValues({});
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  useDiskImageCache = false;
  GoogleFonts.config.allowRuntimeFetching = false;
  final settings = await SettingsStore.load();
  final store = ClientStore(settings)
    ..authState = AuthState.loggedIn
    ..userId = 'U1'
    ..ready = true;
  store.api = _FakeDiscoverApi();
  final sounds = SoundService(settings);
  final voice = VoiceManager(store, settings, sounds);
  final router = buildRouter(store, settings);
  router.go('/discover');

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
        Provider.value(value: sounds),
        ChangeNotifierProvider.value(value: voice),
        ChangeNotifierProvider.value(value: PushService(store, settings)),
        ChangeNotifierProvider(create: (_) => DraftStore()),
      ],
      child: RepaintBoundary(
        key: const ValueKey('root'),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(settings, Brightness.dark),
          routerConfig: router,
        ),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  // Font/network exceptions are expected noise under the test binding; any
  // layout overflow exception is the failure this test exists to catch.
  final layoutErrors = <String>[];
  Object? ex;
  while ((ex = tester.takeException()) != null) {
    final s = '$ex';
    if (s.contains('google_fonts') ||
        s.contains('GoogleFonts') ||
        s.contains('HTTP') ||
        s.contains('SocketException')) {
      continue;
    }
    layoutErrors.add(s.split('\n').take(4).join(' | '));
  }
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('root')),
    );
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ImageByteFormat.png);
    Directory('/tmp/shots').createSync(recursive: true);
    File('/tmp/shots/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
  await tester.pump(const Duration(milliseconds: 200));
  while (tester.takeException() != null) {}
  debugDefaultTargetPlatformOverride = null;
  expect(layoutErrors, isEmpty, reason: layoutErrors.join('\n'));
}

void main() {
  testWidgets(
    'discover directory renders cards without overflow on desktop',
    (t) => _shot(t, const Size(1280, 800), 'discover_desktop'),
  );
  testWidgets(
    'discover directory renders cards without overflow on phone',
    (t) => _shot(t, const Size(390, 844), 'discover_phone'),
  );
  testWidgets('tapping a card opens the details view', (t) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    useDiskImageCache = false;
    GoogleFonts.config.allowRuntimeFetching = false;
    final settings = await SettingsStore.load();
    final store = ClientStore(settings)
      ..authState = AuthState.loggedIn
      ..userId = 'U1'
      ..ready = true;
    store.api = _FakeDiscoverApi();
    final sounds = SoundService(settings);
    final voice = VoiceManager(store, settings, sounds);
    final router = buildRouter(store, settings);
    router.go('/discover');
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
          Provider.value(value: sounds),
          ChangeNotifierProvider.value(value: voice),
          ChangeNotifierProvider.value(value: PushService(store, settings)),
          ChangeNotifierProvider(create: (_) => DraftStore()),
        ],
        child: MaterialApp.router(
          theme: buildTheme(settings, Brightness.dark),
          routerConfig: router,
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    await t.tap(find.text('Chillboio Studios LLC'));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    // The details view shows the join action and the full description —
    // not the bare invite prompt.
    expect(find.text('Join server'), findsOneWidget);
    expect(
      find.text(
        'The official community server for Chillboio Studios — '
        'development updates, sneak peeks and support.',
      ),
      // Once in the card underneath, once full-length in the details view.
      findsNWidgets(2),
    );
    // Drain expected font/network noise; layout failures fail the test.
    Object? ex;
    final layoutErrors = <String>[];
    while ((ex = t.takeException()) != null) {
      final s = '$ex';
      if (s.contains('google_fonts') ||
          s.contains('GoogleFonts') ||
          s.contains('HTTP') ||
          s.contains('SocketException')) {
        continue;
      }
      layoutErrors.add(s.split('\n').take(4).join(' | '));
    }
    debugDefaultTargetPlatformOverride = null;
    expect(layoutErrors, isEmpty, reason: layoutErrors.join('\n'));
  });
}
