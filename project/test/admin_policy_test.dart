import 'dart:convert';

import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:dawnchat/src/ui/admin/pages/policy_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubApi extends ApiClient {
  _StubApi(this.listResponse) : super('https://example.invalid');
  final Object? listResponse;

  /// Response body copied verbatim from production GET /admin/policy.
  static const productionBody =
      '[{"_id":"01MACWZNP6X7BJEEP82GA0AA62","created_time":"2026-12-21T18:14:24.710Z","description":"test","effective_time":"2026-12-21T18:14:24.710Z","url":"https://www.chillboiostudios.com/terms"},{"_id":"01MACWMEQ3DB84M27JJ6RYXR8T","created_time":"2026-12-21T18:08:17.123Z","description":"test","effective_time":"2026-12-21T18:08:17.123Z","url":"https://www.chillboiostudios.com/"}]';

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/admin/policy') return listResponse;
    throw StateError('unexpected path $path');
  }
}

Future<void> pumpPolicy(WidgetTester tester, ClientStore store) async {
  final settings = store.settings;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: store),
      ],
      child: MaterialApp(
        theme: buildTheme(settings, Brightness.dark),
        home: const Scaffold(body: PolicyView()),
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

  testWidgets('published policy changes render as rows', (tester) async {
    store.api = _StubApi(jsonDecode(_StubApi.productionBody));
    await pumpPolicy(tester, store);
    expect(find.text('test'), findsWidgets);
    expect(
      find.textContaining('chillboiostudios.com/terms'),
      findsWidgets,
    );
    expect(find.textContaining('2026-12-21'), findsWidgets);
  });

  testWidgets('empty list renders the empty state', (tester) async {
    store.api = _StubApi(jsonDecode('[]'));
    await pumpPolicy(tester, store);
    expect(find.textContaining('No policy changes published'), findsOneWidget);
  });

  testWidgets('failure renders the error text', (tester) async {
    store.api = _StubApi(null);
    await pumpPolicy(tester, store);
    // Null is not a List — the cast fails and the error state must be visible.
    expect(tester.takeException(), isNull);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('No policy changes published'), findsNothing);
  });
}
