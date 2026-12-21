import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/messaging/markdown_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final sample in [
    ('plain autolink', 'https://example.com'),
    ('markdown link', '[Example Site](https://example.com)'),
    ('formatted markdown link', '[**Bold Link**](https://example.com)'),
  ]) {
    testWidgets('clicking ${sample.$1} inside SelectionArea opens link dialog (#6)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: store),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SelectionArea(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: RichContent(sample.$2),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RichText).first);
      await tester.pumpAndSettle();

      // Untrusted external link opens the link-warning dialog.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('External links can be dangerous!'), findsOneWidget);
    });
  }

  test('parseInApp preserves /discover/bots route', () {
    final bots = parseInApp(
      'https://csinvite.net/discover/bots',
      'https://api.dawn-chat.com',
    );
    expect(bots?.discoverPath, '/discover/bots');

    final chatBots = parseInApp(
      'https://chat.dawn-chat.com/discover/bots',
      'https://api.dawn-chat.com',
    );
    expect(chatBots?.discoverPath, '/discover/bots');

    final servers = parseInApp(
      'https://csinvite.net/discover/servers',
      'https://api.dawn-chat.com',
    );
    expect(servers?.discoverPath, '/discover');
  });
}
