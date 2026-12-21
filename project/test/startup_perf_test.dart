import 'dart:convert';

import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('buildTheme memoizes ThemeData across non-theme setting changes', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();

    final t1 = buildTheme(settings, Brightness.dark);
    settings.setRaw('quickSwitch.recent', ['ch-1', 'ch-2']);
    final t2 = buildTheme(settings, Brightness.dark);
    expect(identical(t1, t2), isTrue);

    settings.mode = 'light';
    final t3 = buildTheme(settings, Brightness.dark);
    expect(identical(t1, t3), isFalse);
    expect(t3.brightness, Brightness.light);
  });

  test('SettingsStore coalesces rapid global writes and persists all keys', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();

    settings.mode = 'light';
    settings.m3Accent = '#112233';
    settings.setRaw('quickSwitch.recent', ['a', 'b']);
    await settings.flushStorage();

    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('dawnchat.state')!) as Map;
    expect(saved['theme.mode'], 'light');
    expect(saved['theme.m3.accent'], '#112233');
    expect(saved['quickSwitch.recent'], ['a', 'b']);
    expect(saved['storage.migrationVersion'], 1);
  });
}
