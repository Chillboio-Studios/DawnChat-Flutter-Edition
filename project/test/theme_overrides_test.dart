import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  test(
    'semantic colour overrides are applied to the generated theme',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      settings.mode = 'dark';
      settings.setRaw(themeOverrideKey('primary'), '#FF0000');
      settings.setRaw(themeOverrideKey('surface'), '#101010');
      settings.setRaw(themeOverrideKey('surfaceContainer'), '#101010');
      settings.setRaw(themeOverrideKey('error'), '#FFCC00');

      final theme = buildTheme(settings, Brightness.dark);

      expect(theme.colorScheme.primary, parseHex('#FF0000'));
      expect(theme.colorScheme.surface, parseHex('#101010'));
      expect(theme.colorScheme.surfaceContainer, parseHex('#101010'));
      expect(theme.scaffoldBackgroundColor, parseHex('#101010'));
      expect(theme.colorScheme.onSurface, Colors.white);
      expect(theme.colorScheme.error, parseHex('#FFCC00'));
      expect(theme.colorScheme.onError, Colors.black);
    },
  );

  test('invalid colour overrides are ignored', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    settings.mode = 'dark';
    final baseline = buildTheme(
      settings,
      Brightness.dark,
    ).colorScheme.primaryContainer;

    settings.setRaw(themeOverrideKey('primaryContainer'), 'not-a-colour');

    expect(
      buildTheme(settings, Brightness.dark).colorScheme.primaryContainer,
      baseline,
    );
  });
}
