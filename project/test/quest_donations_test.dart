import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/core/device.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:dawnchat/src/ui/settings/settings_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Meta's store policy forbids soliciting donations via off-platform payment
/// processors, so every donation surface must vanish when running on a Quest.
void main() {
  Future<List<SettingsCategory>> entries(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    GoogleFonts.config.allowRuntimeFetching = false;
    final settings = await SettingsStore.load();
    final store = ClientStore(settings);
    late List<SettingsCategory> result;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
        ],
        child: MaterialApp(
          theme: buildTheme(settings, Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                result = userSettingsList(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return result;
  }

  Iterable<SettingsEntry> flatten(List<SettingsCategory> cats) sync* {
    for (final cat in cats) {
      yield* cat.entries;
    }
  }

  testWidgets('donate entry is present off-Quest', (tester) async {
    isMetaQuest = false;
    final cats = await entries(tester);
    expect(
      flatten(cats).any((e) => e.title == 'Donate'),
      isTrue,
      reason: 'donations are allowed on every other platform',
    );
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  testWidgets('donate entry is hidden on Meta Quest', (tester) async {
    isMetaQuest = true;
    addTearDown(() => isMetaQuest = false);
    final cats = await entries(tester);
    expect(
      flatten(cats).any((e) => e.title == 'Donate'),
      isFalse,
      reason: 'Meta store policy forbids off-platform donation links',
    );
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });
}
