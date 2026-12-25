import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/account_draft_store.dart';
import 'package:dawnchat/src/state/draft_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/voice/voice_manager.dart';
import 'package:dawnchat/src/ui/interface/interface_shell.dart';
import 'package:dawnchat/src/ui/interface/server_rail.dart';
import 'package:dawnchat/src/ui/interface/sidebars.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone navigation unification: one rail + sidebar implementation is
/// the navigation surface on every platform. On phones it fills the screen
/// while browsing (no channel open) and slides in as a drawer over channel
/// content — there is no separate mobile-only page hierarchy anymore.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ClientStore> pumpShell(WidgetTester tester, String location) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final store = ClientStore(settings)
      ..authState = AuthState.loggedIn
      ..connection = LinkState.connected
      ..ready = true;
    store.servers['s1'] = {
      '_id': 's1',
      'name': 'Test Server',
      'channels': ['c1'],
    };
    store.channels['c1'] = {
      '_id': 'c1',
      'name': 'general',
      'channel_type': 'TextChannel',
      'server': 's1',
    };
    final sounds = SoundService(settings);
    final voice = VoiceManager(store, settings, sounds);
    final drafts = AccountDraftStore(settings);
    // A real router, shaped like production's: the shell wraps every route
    // and receives the location, pages are plain markers.
    final router = GoRouter(
      initialLocation: location,
      routes: [
        ShellRoute(
          builder: (c, s, child) =>
              InterfaceShell(location: s.uri.path, child: child),
          routes: [
            GoRoute(
              path: '/server/:server',
              builder: (c, s) => const SizedBox(),
              routes: [
                GoRoute(
                  path: 'channel/:channel',
                  builder: (c, s) => const Text('CHANNEL CONTENT'),
                ),
              ],
            ),
            GoRoute(
              path: '/conversations',
              builder: (c, s) => const SizedBox(),
            ),
            GoRoute(path: '/app', builder: (c, s) => const Text('HOME CONTENT')),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
          Provider.value(value: sounds),
          ChangeNotifierProvider.value(value: voice),
          ChangeNotifierProvider<DraftStore>.value(value: drafts),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    return store;
  }

  void usePhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  bool anyScaffoldHasDrawer(WidgetTester tester) => tester
      .widgetList<Scaffold>(find.byType(Scaffold))
      .any((s) => s.drawer != null);

  testWidgets(
    'browsing a server on a phone shows rail and channel list full-screen with no drawer',
    (tester) async {
      usePhone(tester);
      await pumpShell(tester, '/server/s1');
      await tester.pump();

      expect(find.byType(ServerRail), findsOneWidget);
      expect(find.byType(ServerSidebar), findsOneWidget);
      expect(find.text('general'), findsOneWidget);
      // Browsing IS the navigation surface — there is nothing for a drawer
      // to add, so the scaffold does not build one.
      expect(anyScaffoldHasDrawer(tester), isFalse);
      // The bottom tabs remain at the browsing roots.
      expect(find.byType(NavigationBar), findsOneWidget);
    },
  );

  testWidgets(
    'an open channel on a phone keeps the navigation surface in the drawer over the content',
    (tester) async {
      usePhone(tester);
      await pumpShell(tester, '/server/s1/channel/c1');
      await tester.pump();

      expect(find.text('CHANNEL CONTENT'), findsOneWidget);
      expect(anyScaffoldHasDrawer(tester), isTrue);
      // Channel composition hides the tab bar.
      expect(find.byType(NavigationBar), findsNothing);
    },
  );

  testWidgets(
    'conversations browsing on a phone is the rail plus home sidebar full-screen',
    (tester) async {
      usePhone(tester);
      await pumpShell(tester, '/conversations');
      await tester.pump();

      expect(find.byType(ServerRail), findsOneWidget);
      expect(find.byType(HomeSidebar), findsOneWidget);
      expect(anyScaffoldHasDrawer(tester), isFalse);
    },
  );

  testWidgets('home content on a phone keeps drawer navigation', (
    tester,
  ) async {
    usePhone(tester);
    await pumpShell(tester, '/app');
    await tester.pump();

    expect(find.text('HOME CONTENT'), findsOneWidget);
    expect(anyScaffoldHasDrawer(tester), isTrue);
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('desktop widths never enter the browsing state', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpShell(tester, '/server/s1');
    await tester.pump();

    // Desktop keeps the persistent rail + sidebar beside the content at all
    // times and has no drawer at all.
    expect(find.byType(ServerRail), findsOneWidget);
    expect(find.byType(ServerSidebar), findsOneWidget);
    expect(anyScaffoldHasDrawer(tester), isFalse);
  });

  group('communitiesTargetPath', () {
    Future<(ClientStore, SettingsStore)> fixture(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);
      return (store, settings);
    }

    test('zero-server accounts land on the empty communities page', () async {
      final (store, settings) = await fixture({});
      expect(communitiesTargetPath(store, settings), '/communities');
    });

    test('falls back to the first server without history', () async {
      final (store, settings) = await fixture({});
      store.servers['s1'] = {'_id': 's1', 'name': 'A', 'channels': const []};
      expect(communitiesTargetPath(store, settings), '/server/s1');
    });

    test('resumes the last-viewed server when still joined', () async {
      final (store, settings) = await fixture({});
      store.servers['s1'] = {'_id': 's1', 'name': 'A', 'channels': const []};
      store.servers['s2'] = {'_id': 's2', 'name': 'B', 'channels': const []};
      settings.setRaw('layout.lastServer', 's2');
      expect(communitiesTargetPath(store, settings), '/server/s2');
    });

    test('ignores a last-viewed server the user has left', () async {
      final (store, settings) = await fixture({});
      store.servers['s1'] = {'_id': 's1', 'name': 'A', 'channels': const []};
      settings.setRaw('layout.lastServer', 'gone');
      expect(communitiesTargetPath(store, settings), '/server/s1');
    });
  });
}
