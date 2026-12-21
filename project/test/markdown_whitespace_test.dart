import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:dawnchat/src/ui/messaging/markdown_view.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The markdown parser collapses blank lines into paragraph splits, losing
/// both their presence and their count. RichContent re-injects them as
/// zero-width-space lines so messages render with the exact whitespace the
/// sender typed.
void main() {
  const z = '\u200B';

  Future<WidgetTester> pumpContent(WidgetTester tester, String content) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    GoogleFonts.config.allowRuntimeFetching = false;
    final settings = await SettingsStore.load();
    final store = ClientStore(settings);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
        ],
        child: MaterialApp(
          theme: buildTheme(settings, Brightness.dark),
          home: Scaffold(body: RichContent(content)),
        ),
      ),
    );
    await tester.pump();
    return tester;
  }

  String plainText(WidgetTester tester) {
    final texts = tester.widgetList<Text>(find.byType(Text));
    final selectable = tester.widgetList<SelectableText>(
      find.byType(SelectableText),
    );
    return [
      ...texts.map((t) => t.textSpan?.toPlainText() ?? t.data ?? ''),
      ...selectable.map((t) => t.textSpan?.toPlainText() ?? t.data ?? ''),
    ].join('');
  }

  testWidgets('blank lines survive rendering with exact count', (tester) async {
    await pumpContent(tester, 'test\n\n\ntest');
    final plain = plainText(tester);
    expect(
      plain,
      contains('test\n$z\n$z\ntest'),
      reason: 'two blank lines should render as two invisible lines',
    );
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  testWidgets('single blank line survives', (tester) async {
    await pumpContent(tester, 'a\n\nb');
    expect(plainText(tester), contains('a\n$z\nb'));
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  testWidgets('leading and trailing blank lines survive', (tester) async {
    await pumpContent(tester, '\n\nhi\n\n');
    final plain = plainText(tester);
    expect(plain, contains('$z\n$z\nhi\n$z\n$z'));
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  testWidgets('blank lines inside fenced code are not injected', (
    tester,
  ) async {
    await pumpContent(tester, '```\nline1\n\nline2\n```');
    final plain = plainText(tester);
    expect(plain, contains('line1\n\nline2'));
    expect(plain, isNot(contains(z)));
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });
}
