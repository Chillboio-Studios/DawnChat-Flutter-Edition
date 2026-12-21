import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/share/share_target.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('share target picker lists message channels and filters search', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final store = ClientStore(settings)..userId = 'me';
    store.servers['server'] = {
      '_id': 'server',
      'name': 'Test server',
      'owner': 'me',
      'channels': ['text', 'voice'],
    };
    store.channels.addAll({
      'text': {
        '_id': 'text',
        'server': 'server',
        'channel_type': 'TextChannel',
        'name': 'general',
      },
      'voice': {
        '_id': 'voice',
        'server': 'server',
        'channel_type': 'VoiceChannel',
        'name': 'voice-only',
      },
      'group': {
        '_id': 'group',
        'channel_type': 'Group',
        'name': 'group chat',
        'recipients': ['me', 'other'],
      },
    });

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: const MaterialApp(
          home: Scaffold(
            body: ShareTargetPicker(
              hasAttachments: false,
              sharedText: 'hello',
              attachmentCount: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('general'), findsOneWidget);
    expect(find.text('group chat'), findsOneWidget);
    expect(find.text('voice-only'), findsNothing);

    await tester.enterText(find.byType(TextField), 'group');
    await tester.pump();
    expect(find.text('general'), findsNothing);
    expect(find.text('group chat'), findsOneWidget);
  });
}
