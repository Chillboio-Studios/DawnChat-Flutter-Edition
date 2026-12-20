import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/settings/channel_settings.dart';
import 'package:dawnchat/src/ui/settings/profile_editor.dart';
import 'package:dawnchat/src/ui/settings/server_settings.dart';
import 'package:dawnchat/src/ui/settings/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'ProfilePage image fields stack cleanly without squishing on narrow screens (#7)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);
      store.userId = '01USER00000000000000000001';
      store.users[store.userId!] = {
        '_id': store.userId,
        'username': 'tristan',
        'discriminator': '0001',
        'display_name': 'Tristan',
        'avatar': {'_id': 'av1', 'tag': 'avatars', 'filename': 'a.png'},
      };

      tester.view.physicalSize = const Size(340, 800);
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
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: ProfilePage(onNavigate: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final bannerTitleSize = tester.getSize(find.text('Banner'));
      expect(bannerTitleSize.width, greaterThan(40));
      expect(bannerTitleSize.height, lessThan(30));
    },
  );

  testWidgets(
    'SettingsPage, ServerSettingsPage, and ChannelSettingsPage render cleanly across narrow and tablet widths (#7)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);
      store.userId = '01USER00000000000000000001';
      store.users[store.userId!] = {
        '_id': store.userId,
        'username': 'tristan',
        'discriminator': '0001',
        'display_name': 'Tristan',
      };
      store.servers['srv1'] = {
        '_id': 'srv1',
        'name': 'Test Server',
        'owner': store.userId,
        'channels': ['ch1'],
        'roles': <String, dynamic>{},
      };
      store.channels['ch1'] = {
        '_id': 'ch1',
        'channel_type': 'TextChannel',
        'server': 'srv1',
        'name': 'general',
      };

      addTearDown(tester.view.reset);

      for (final width in [360.0, 680.0, 960.0]) {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;

        for (final page in [
          const SettingsPage(initialPage: 'appearance'),
          const ServerSettingsPage(serverId: 'srv1'),
          const ChannelSettingsPage(channelId: 'ch1'),
        ]) {
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: settings),
                ChangeNotifierProvider.value(value: store),
              ],
              child: MaterialApp(home: page),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  testWidgets(
    'ServerSettingsPage preserves unsaved edits across 760px resize and keeps Delete Server in compact menu',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);
      store.userId = '01USER00000000000000000001';
      store.servers['srv1'] = {
        '_id': 'srv1',
        'name': 'Original Name',
        'owner': store.userId,
        'channels': <String>[],
        'roles': <String, dynamic>{},
      };

      tester.view.physicalSize = const Size(800, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: store),
          ],
          child: const MaterialApp(home: ServerSettingsPage(serverId: 'srv1')),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'Unsaved Draft');
      await tester.pump();

      // Resize across the 760px breakpoint into compact mode.
      tester.view.physicalSize = const Size(700, 800);
      await tester.pumpAndSettle();

      // Draft survives resize without remounting the editor.
      expect(find.text('Unsaved Draft'), findsOneWidget);

      // Compact menu includes Delete Server for authorized owners.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Delete Server'), findsOneWidget);
    },
  );
}
