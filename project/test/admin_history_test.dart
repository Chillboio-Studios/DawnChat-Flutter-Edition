import 'dart:convert';

import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:dawnchat/src/ui/admin/pages/history_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubApi extends ApiClient {
  _StubApi(this.listResponse) : super('https://example.invalid');
  final Object? listResponse;

  /// Shaped exactly like the live endpoint: a bare array of entries whose
  /// keys match nameHistoryJSON in the Go api (id/created_at/entity_type/
  /// entity_id/entity_label/field/old_value/new_value/actor_id).
  static const productionBody =
      '[{"id":"01MENTRY1","created_at":"2026-12-21T18:14:24.710Z","entity_type":"user","entity_id":"01MUSER1","entity_label":"Alice","field":"username","old_value":"alice_old","new_value":"alice_new","actor_id":"01MADMIN1"}]';

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/admin/history') return listResponse;
    throw StateError('unexpected path $path');
  }
}

Future<void> pumpHistory(WidgetTester tester, ClientStore store) async {
  final settings = store.settings;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
      ],
      child: MaterialApp(
        theme: buildTheme(settings, Brightness.dark),
        home: const Scaffold(body: HistoryView()),
      ),
    ),
  );
  await tester.pumpAndSettle(const Duration(seconds: 2));
}

void main() {
  late SettingsStore settings;
  late ClientStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
    settings = await SettingsStore.load();
    store = ClientStore(settings);
  });

  testWidgets('history entries render from the bare-array response', (tester) async {
    store.api = _StubApi(jsonDecode(_StubApi.productionBody));
    await pumpHistory(tester, store);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('alice_old'), findsOneWidget);
    expect(find.textContaining('2026-12-21'), findsOneWidget);
  });

  testWidgets('empty array renders the empty state', (tester) async {
    store.api = _StubApi(jsonDecode('[]'));
    await pumpHistory(tester, store);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('No history entries'), findsWidgets);
  });
}
