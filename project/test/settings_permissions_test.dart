import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/settings/permission_editor.dart';
import 'package:dawnchat/src/ui/settings/role_editor.dart';
import 'package:dawnchat/src/ui/settings/server_settings.dart';
import 'package:dawnchat/src/ui/settings/channel_settings.dart';
import 'package:dawnchat/src/ui/settings/settings_pages.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ApiClient {
  _Api() : super('https://example.invalid');
  final calls = <(String, String, Object?)>[];
  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    final user = <String, dynamic>{
      '_id': 'bot',
      'username': 'Helper',
      'display_name': 'Helper',
      'bot': {'owner': 'owner'},
    };
    if (path == '/bots/bot') {
      return {
        'bot': {'token': 'test-token', 'public': true},
        'user': user,
      };
    }
    if (path == '/users/bot/profile') return {'content': 'Existing bot bio'};
    if (path == '/users/bot') return user;
    throw StateError('Unexpected GET $path');
  }

  @override
  String defaultAvatar(String userId) => '';
  @override
  Future<dynamic> patch(String path, [Object? body]) async {
    calls.add(('PATCH', path, body));
    return <String, dynamic>{};
  }

  @override
  Future<dynamic> put(String path, [Object? body]) async {
    calls.add(('PUT', path, body));
    return <String, dynamic>{};
  }
}

void main() {
  test('tri-state changes preserve unrelated keys and deny values', () {
    const bypass = 'com.dawnchat.permissions.BypassSlowmode';
    const move = 'com.dawnchat.permissions.MoveMembers';
    const video = 'com.dawnchat.permissions.Video';
    final initial = PermissionValue({bypass: true, move: false});
    final deny = initial.change(video, PermissionChoice.deny);
    expect(deny.map[bypass], isTrue);
    expect(deny.map[move], isFalse);
    expect(deny.map[video], isFalse);
    final allow = deny.change(video, PermissionChoice.allow);
    expect(allow.choice(video), PermissionChoice.allow);
    expect(allow.map[move], isFalse);
    final neutral = allow.change(video, PermissionChoice.neutral);
    expect(neutral.map[bypass], isTrue);
    expect(neutral.map[move], isFalse);
    expect(neutral.map.containsKey(video), isFalse);
    expect(PermissionValue.from(deny.cached).payload, deny.payload);
  });

  testWidgets(
    'server roles open a binary editor and save grant permissions',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final api = _Api();
      final store = ClientStore(settings)
        ..api = api
        ..userId = 'owner';
      store.servers['server'] = {
        '_id': 'server',
        'name': 'Test server',
        'owner': 'owner',
        'roles': {
          'role': <String, dynamic>{
            'name': 'Moderator',
            'rank': 1,
            'hoist': true,
            'permissions': {
              'com.dawnchat.permissions.BypassSlowmode': true,
              'com.dawnchat.permissions.MoveMembers': false,
            },
          },
        },
      };
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: store,
          child: const MaterialApp(
            home: ServerSettingsPage(serverId: 'server'),
          ),
        ),
      );
      await tester.tap(find.text('Roles'));
      await tester.pump();
      await tester.tap(find.text('Moderator'));
      await tester.pump();
      expect(find.byType(RoleEditor), findsOneWidget);
      expect(find.text('Hoist Role'), findsOneWidget);
      final editor = tester.widget<PermissionEditor>(
        find.byType(PermissionEditor),
      );
      // Binary role editor: switches, not the tri-state segmented control.
      expect(find.byType(SegmentedButton<PermissionChoice>), findsNothing);
      expect(find.byType(Switch), findsWidgets);
      // Administrator is grantable on roles, so its row is visible here.
      expect(find.text('Administrator'), findsOneWidget);
      editor.onChanged(
        editor.value.change(
          'com.dawnchat.permissions.Video',
          PermissionChoice.allow,
        ),
      );
      await tester.pump();
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(api.calls, isNotEmpty);
      final request = api.calls.where((call) => call.$1 == 'PUT').single;
      expect(request.$2, '/servers/server/permissions/role');
      // The legacy deny on MoveMembers round-trips untouched: stripping it
      // silently could escalate members, so only an explicit toggle rewrites
      // a key.
      expect(request.$3, {
        'permissions': {
          'com.dawnchat.permissions.BypassSlowmode': true,
          'com.dawnchat.permissions.MoveMembers': false,
          'com.dawnchat.permissions.Video': true,
        },
      });
      expect(
        (store.servers['server']!['roles'] as Map)['role']['permissions'],
        {
          'com.dawnchat.permissions.BypassSlowmode': true,
          'com.dawnchat.permissions.MoveMembers': false,
          'com.dawnchat.permissions.Video': true,
        },
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      settings.dispose();
    },
  );

  testWidgets('channel role overrides preserve deny and high permission bits', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final api = _Api();
    final store = ClientStore(settings)
      ..api = api
      ..userId = 'owner';
    store.servers['server'] = {
      'owner': 'owner',
      'roles': {
        'role': {'name': 'Moderator', 'rank': 1},
      },
    };
    store.channels['channel'] = {
      '_id': 'channel',
      'channel_type': 'TextChannel',
      'name': 'general',
      'server': 'server',
      'role_permissions': {
        'role': {
          'com.dawnchat.permissions.BypassSlowmode': true,
          'com.dawnchat.permissions.MoveMembers': false,
        },
      },
    };
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: store,
        child: const MaterialApp(
          home: ChannelSettingsPage(channelId: 'channel'),
        ),
      ),
    );
    await tester.tap(find.text('Permissions'));
    await tester.pump();
    await tester.tap(find.text('Moderator'));
    await tester.pumpAndSettle();
    final editor = tester.widget<PermissionEditor>(
      find.byType(PermissionEditor),
    );
    editor.onChanged(
      editor.value.change(
        'com.dawnchat.permissions.Video',
        PermissionChoice.deny,
      ),
    );
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Save permissions');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final request = api.calls.where((call) => call.$1 == 'PUT').single;
    expect(request.$2, '/channels/channel/permissions/role');
    expect(request.$3, {
      'permissions': {
        'com.dawnchat.permissions.BypassSlowmode': true,
        'com.dawnchat.permissions.MoveMembers': false,
        'com.dawnchat.permissions.Video': false,
      },
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
  });

  testWidgets('bot settings edit the bot profile rather than the owner', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final api = _Api();
    final store = ClientStore(settings)
      ..api = api
      ..userId = 'owner';
    store.users['owner'] = {'_id': 'owner', 'username': 'Owner'};
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: settings),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BotView(id: 'bot', onBack: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Existing bot bio'), findsOneWidget);
    expect(find.text('Reset Token'), findsOneWidget);
    expect(find.text('Invite Bot'), findsOneWidget);
    final name = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.labelText == 'Display Name',
    );
    await tester.enterText(name, 'Updated Helper');
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    final request = api.calls.where((call) => call.$1 == 'PATCH').single;
    expect(request.$2, '/users/bot');
    expect(request.$3, {'display_name': 'Updated Helper'});
    expect(store.users['owner']!['username'], 'Owner');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
  });
}
