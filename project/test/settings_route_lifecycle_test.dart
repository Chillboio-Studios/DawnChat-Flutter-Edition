import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/settings/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'showSettings survives caller widget unmount and route rebuild (#13, #9)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);
      final showCaller = ValueNotifier<bool>(true);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: store),
          ],
          child: MaterialApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: showCaller,
              builder: (_, visible, _) => visible
                  ? Builder(
                      builder: (context) => Scaffold(
                        body: ElevatedButton(
                          onPressed: () => showSettings(context),
                          child: const Text('Open settings'),
                        ),
                      ),
                    )
                  : const Scaffold(body: Text('Loading')),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      // Unmount the originating widget (simulating account switch to
      // LoadingScreen or window resize across desktop/mobile breakpoints),
      // then force a viewport resize so the pushed route rebuilds.
      showCaller.value = false;
      await tester.pump();

      tester.view.physicalSize = const Size(500, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(SettingsPage), findsOneWidget);
    },
  );
}
