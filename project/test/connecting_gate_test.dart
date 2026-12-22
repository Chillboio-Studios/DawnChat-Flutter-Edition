import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/voice/voice_manager.dart';
import 'package:dawnchat/src/ui/interface/interface_shell.dart';
import 'package:dawnchat/src/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(ClientStore, WidgetTester)> pumpShell(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final store = ClientStore(settings)
      ..authState = AuthState.loggedIn
      ..connection = LinkState.connecting;
    final sounds = SoundService(settings);
    final voice = VoiceManager(store, settings, sounds);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
          Provider.value(value: sounds),
          ChangeNotifierProvider.value(value: voice),
        ],
        child: const MaterialApp(
          home: InterfaceShell(location: '/app', child: SizedBox()),
        ),
      ),
    );
    return (store, tester);
  }

  testWidgets(
    'post-login gate escalates from spinner to retry/sign-out after the grace period',
    (tester) async {
      await pumpShell(tester);
      await tester.pump();

      // Initially the plain loading screen — no escalation yet.
      expect(find.byType(LoadingScreen), findsOneWidget);
      expect(find.text('Taking longer than expected…'), findsNothing);

      // Still a plain spinner just before the grace period ends.
      await tester.pump(const Duration(seconds: 11));
      expect(find.text('Taking longer than expected…'), findsNothing);

      // Past the grace period the user must never be stuck at a bare
      // spinner: the retry and sign-out escapes appear.
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Taking longer than expected…'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      expect(find.byType(LoadingScreen), findsNothing);
    },
  );

  testWidgets('try again re-arms the grace period', (tester) async {
    await pumpShell(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 13));
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();

    // Back to the plain spinner while the fresh attempt runs.
    expect(find.byType(LoadingScreen), findsOneWidget);
    expect(find.text('Taking longer than expected…'), findsNothing);

    // And the escalation comes back if the retry also stalls.
    await tester.pump(const Duration(seconds: 13));
    expect(find.text('Taking longer than expected…'), findsOneWidget);
  });

  testWidgets('reaching ready never escalates', (tester) async {
    final (store, _) = await pumpShell(tester);
    await tester.pump();
    store
      ..ready = true
      ..connection = LinkState.connected
      ..notifyListeners();
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('Taking longer than expected…'), findsNothing);
  });
}
