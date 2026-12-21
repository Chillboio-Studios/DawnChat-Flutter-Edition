import 'dart:convert';

import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migrates the legacy single session and flat account keys', () async {
    SharedPreferences.setMockInitialValues({
      'dawnchat.state': jsonEncode({
        'auth.default.token': 'token-a',
        'auth.default.sessionId': 'session-a',
        'auth.default.userId': 'user-a',
        'favourites.store': {
          'gifs': <dynamic>[],
          'emojis': {
            'favourites': <dynamic>[],
            'usageMap': <String, dynamic>{},
          },
        },
        'layout.lastActivePath': '/channel/legacy',
        'layout.nextPath': '/channel/login-target',
        'push.subscription': 'desktop-subscription',
        'theme.mode': 'dark',
      }),
    });

    final settings = await SettingsStore.load();

    expect(settings.tokenFor(null), 'token-a');
    expect(settings.sessionIdFor(null), 'session-a');
    expect(settings.userIdFor(null), 'user-a');
    expect(settings.accountScope, AccountScope.forHost(null, 'user-a'));
    expect(settings.lastActivePath, '/channel/legacy');
    expect(settings.nextPath, '/channel/login-target');
    expect(settings.savedPush, 'desktop-subscription');
    expect(settings.mode, 'dark');
    expect(settings.raw<Map>('favourites.store'), isNotNull);

    final prefs = await SharedPreferences.getInstance();
    final favouritesKey = AccountStorageKeys.keyFor(
      AccountScope.forHost(null, 'user-a'),
      'favourites.store',
    );
    expect(prefs.getString(favouritesKey), isNotNull);
    final global = jsonDecode(prefs.getString('dawnchat.state')!) as Map;
    expect(global.containsKey('favourites.store'), isFalse);
    expect(global.containsKey('layout.lastActivePath'), isFalse);
    expect(global.containsKey('push.subscription'), isFalse);
    expect(global['layout.nextPath'], '/channel/login-target');
    expect(global['theme.mode'], 'dark');
    expect(global.containsKey('auth.default.token'), isFalse);
  });

  test(
    'account-scoped keys are isolated and restored when switching',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();

      await settings.addSession(null, 'token-a', 'session-a', 'user-a');
      settings.setRaw('layout.lastActivePath', '/channel/a');
      settings.setRaw('favourites.store', {'owner': 'a'});
      settings.holdActiveSession(null);

      await settings.addSession(null, 'token-b', 'session-b', 'user-b');
      expect(settings.raw('layout.lastActivePath'), isNull);
      expect(settings.raw('favourites.store'), isNull);
      settings.setRaw('layout.lastActivePath', '/channel/b');
      settings.setRaw('favourites.store', {'owner': 'b'});

      await settings.activateSession(null, 'user-a');
      expect(settings.raw('layout.lastActivePath'), '/channel/a');
      expect((settings.raw<Map>('favourites.store')!)['owner'], 'a');

      await settings.activateSession(null, 'user-b');
      expect(settings.raw('layout.lastActivePath'), '/channel/b');
      expect((settings.raw<Map>('favourites.store')!)['owner'], 'b');
      expect(settings.mode, isNot('a'));
    },
  );

  test(
    'duplicate account logins are rejected while the account is stowed',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      await settings.addSession(null, 'token-a', 'session-a', 'user-a');
      settings.holdActiveSession(null);

      expect(
        () => settings.addSession(null, 'token-a2', 'session-a2', 'user-a'),
        throwsA(
          isA<AccountAuthException>().having(
            (e) => e.code,
            'code',
            AccountAuthException.duplicateLogin,
          ),
        ),
      );
    },
  );

  test('unowned legacy account keys are adopted by the first login', () async {
    SharedPreferences.setMockInitialValues({
      'dawnchat.state': jsonEncode({
        'layout.lastActivePath': '/channel/legacy',
        'favourites.store': {'legacy': true},
      }),
    });
    final settings = await SettingsStore.load();
    expect(settings.accountScope, isNull);
    expect(settings.raw('layout.lastActivePath'), isNull);

    await settings.addSession(null, 'token-a', 'session-a', 'user-a');
    expect(settings.raw('layout.lastActivePath'), '/channel/legacy');
    expect((settings.raw<Map>('favourites.store')!)['legacy'], isTrue);
  });

  test('orphaned physical account keys are pruned at startup', () async {
    final orphan = AccountScope.forHost(null, 'deleted-user');
    final orphanKey = AccountStorageKeys.keyFor(
      orphan,
      'layout.lastActivePath',
    );
    SharedPreferences.setMockInitialValues({orphanKey: jsonEncode('/old')});

    await SettingsStore.load();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().contains(orphanKey), isFalse);
  });

  test('active sessions are independent per host', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await settings.addSession(null, 'token-a', 'session-a', 'user-a');
    await settings.addSession('example.com', 'token-b', 'session-b', 'user-b');

    expect(settings.userIdFor(null), 'user-a');
    expect(settings.userIdFor('example.com'), 'user-b');
    expect(settings.tokenFor(null), 'token-a');
    expect(settings.tokenFor('example.com'), 'token-b');
  });

  test('failed sync uploads requeue into the producing account', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await settings.addSession(null, 'token-a', 'session-a', 'user-a');
    final scopeA = settings.accountScope!;

    settings.touchSync('favourites');
    final payload = settings.takeSyncPayload();
    expect(settings.syncQueue, isEmpty);

    settings.holdActiveSession(null);
    await settings.addSession(null, 'token-b', 'session-b', 'user-b');
    settings.requeueSyncFor(scopeA, payload.payload.keys);

    // User B must not inherit or upload user A's dirty keys.
    expect(settings.syncQueue, isEmpty);
    await settings.activateSession(null, 'user-a');
    expect(settings.syncQueue, contains('favourites'));
  });

  test(
    'older semantically equal sync data does not conflict by key order',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      await settings.addSession(null, 'token-a', 'session-a', 'user-a');

      settings.touchSync('favourites');
      final revision = settings.revision('favourites');
      settings.syncQueue.clear();
      final exported = jsonDecode(settings.exportSync('favourites')) as Map;
      final reordered = jsonEncode({
        'emojis': exported['emojis'],
        'gifs': exported['gifs'],
      });

      settings.importSync('favourites', revision - 1, reordered);
      expect(settings.syncQueue, isEmpty);

      final changed = jsonEncode({
        'emojis': exported['emojis'],
        'gifs': [
          {
            'url': 'https://example.com/a.gif',
            'name': 'a',
            'preview': 'https://example.com/a.png',
            'favouritedAt': DateTime.now().toUtc().toIso8601String(),
          },
        ],
      });
      settings.importSync('favourites', revision - 1, changed);
      expect(settings.syncQueue, contains('favourites'));
    },
  );
}
