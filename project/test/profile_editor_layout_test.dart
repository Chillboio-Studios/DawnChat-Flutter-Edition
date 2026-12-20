import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/settings/profile_editor.dart';
import 'package:flutter/material.dart';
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
      // Banner title must have plenty of width (not crushed to 1-2 chars).
      final bannerTitleSize = tester.getSize(find.text('Banner'));
      expect(bannerTitleSize.width, greaterThan(40));
      expect(bannerTitleSize.height, lessThan(30));
    },
  );
}
