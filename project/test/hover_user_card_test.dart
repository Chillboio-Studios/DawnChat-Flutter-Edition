import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/profile/hover_user_card.dart';
import 'package:dawnchat/src/ui/profile/profile.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('hovering a user trigger shows and hides the rich card', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final store = ClientStore(settings);
    addTearDown(store.dispose);
    store.users['u1'] = {
      '_id': 'u1',
      'username': 'tester',
      'discriminator': '0001',
      'relationship': 'Friend',
      'online': true,
    };

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: HoverUserCard(userId: 'u1', child: Text('tester')),
            ),
          ),
        ),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('tester')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(UserCardView), findsOneWidget);

    await mouse.moveTo(const Offset(2, 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));

    expect(find.byType(UserCardView), findsNothing);

    Object? exception;
    while ((exception = tester.takeException()) != null) {
      final text = '$exception';
      if (!text.contains('google_fonts') && !text.contains('GoogleFonts')) {
        throw Exception(text);
      }
    }
  });
}
