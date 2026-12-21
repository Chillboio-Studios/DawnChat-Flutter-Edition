import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/api/permissions.dart';
import 'package:dawnchat/src/api/preview_guarded_api_client.dart';
import 'package:dawnchat/src/api/role_preview.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ApiClient whose requests fail immediately, so logout's best-effort session
/// teardown never touches the network in tests.
class _OfflineApi extends ApiClient {
  _OfflineApi() : super('https://example.invalid');

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) => Future.error(StateError('offline'));
}

/// Mirrors the web client's `viewAs.test.ts` (packages/client/src/interface/
/// navigation/channels/viewAs.test.ts) against the Flutter port: one server
/// we own, three roles and channels gated behind role overrides.
Future<ClientStore> setup({String userId = 'me'}) async {
  SharedPreferences.setMockInitialValues({});
  final settings = await SettingsStore.load();
  addTearDown(settings.dispose);
  final store = ClientStore(settings)..userId = userId;

  store.users[userId] = {'_id': userId, 'username': userId};
  store.servers['server'] = {
    '_id': 'server',
    'owner': 'me',
    'name': 'Server',
    'channels': ['general', 'memes', 'staff'],
    'categories': [
      {
        'id': 'main',
        'title': 'Main',
        'channels': ['general', 'memes'],
      },
      {
        'id': 'team',
        'title': 'Team',
        'channels': ['staff'],
      },
    ],
    'default_permissions': {
      Perm.viewChannel: true,
      Perm.readMessageHistory: true,
      Perm.sendMessage: true,
    },
    'roles': {
      'mod': {'name': 'Mod', 'permissions': <String, dynamic>{}, 'rank': 1},
      'member': {'name': 'Member', 'permissions': <String, dynamic>{}, 'rank': 5},
      'helper': {'name': 'Helper', 'permissions': <String, dynamic>{}, 'rank': 6},
    },
  };

  void channel(String id, [Map<String, dynamic> extra = const {}]) {
    store.channels[id] = {
      '_id': id,
      'channel_type': 'TextChannel',
      'server': 'server',
      'name': id,
      ...extra,
    };
  }

  channel('general');
  channel('memes', {
    'default_permissions': {Perm.viewChannel: false},
    'role_permissions': {
      'helper': {Perm.viewChannel: true},
    },
  });
  channel('staff', {
    'default_permissions': {Perm.viewChannel: false},
    'role_permissions': {
      'mod': {Perm.viewChannel: true},
    },
  });

  store.members['server'] = {
    'me': {
      '_id': {'server': 'server', 'user': 'me'},
      'joined_at': '2024-01-01T00:00:00Z',
      'roles': <String>[],
    },
    'other': {
      '_id': {'server': 'server', 'user': 'other'},
      'joined_at': '2024-01-01T00:00:00Z',
      'roles': <String>[],
    },
  };
  return store;
}

List<String> visibleIds(ClientStore store) => [
  for (final c in store.channelsOfServer('server')) c['_id'] as String,
];

void main() {
  group('view server as role', () {
    test('the owner sees everything when not previewing', () async {
      final store = await setup();
      expect(visibleIds(store), ['general', 'memes', 'staff']);
      expect(store.can('memes', Perm.viewChannel), isTrue);
      expect(store.can('staff', Perm.viewChannel), isTrue);
    });

    test('previewing no roles hides gated channels', () async {
      final store = await setup();
      store.setViewAs('server');
      expect(visibleIds(store), ['general']);
      expect(store.serverReadOnly('server'), isTrue);
      expect(store.hasOwnerPrivileges('server'), isFalse);
    });

    test('previewing several roles combines them', () async {
      final store = await setup();
      store.setViewAs('server', ['member', 'helper']);
      expect(visibleIds(store), ['general', 'memes']);

      store.setViewAs('server', ['helper', 'mod']);
      expect(visibleIds(store), ['general', 'memes', 'staff']);
    });

    test('stopping the preview restores real permissions', () async {
      final store = await setup();
      store.setViewAs('server', ['member']);
      expect(visibleIds(store), ['general']);
      store.setViewAs();
      expect(store.viewAs, isNull);
      expect(visibleIds(store), ['general', 'memes', 'staff']);
    });

    test('our rank follows the preview but the real rank does not', () async {
      final store = await setup();
      store.setViewAs('server', ['member', 'mod']);
      expect(store.memberRank('server', 'me'), 1);
      expect(store.realMemberRank('server', 'me'), double.negativeInfinity);
    });

    test('previewing no roles ranks as infinity', () async {
      final store = await setup();
      store.setViewAs('server');
      expect(store.memberRank('server', 'me'), double.infinity);
      expect(store.realMemberRank('server', 'me'), double.negativeInfinity);
    });

    test('owner privileges are suspended while previewing', () async {
      final store = await setup();
      expect(store.hasOwnerPrivileges('server'), isTrue);

      store.setViewAs('server', ['mod']);
      expect(store.hasOwnerPrivileges('server'), isFalse);

      store.setViewAs();
      expect(store.hasOwnerPrivileges('server'), isTrue);
    });

    test('the owner grant-all is suspended in permission calculation', () async {
      final store = await setup();
      // The owner normally holds every permission, including in channels that
      // deny them to everyone else.
      expect(store.can('memes', Perm.manageServer), isTrue);
      store.setViewAs('server', ['member']);
      expect(store.can('memes', Perm.manageServer), isFalse);
      expect(store.canInServer('server', Perm.manageServer), isFalse);
      // ...but default server permissions still apply to the stand-in.
      expect(store.can('general', Perm.sendMessage), isTrue);
    });

    test('privileged users lose grant-all while previewing', () async {
      final store = await setup();
      store.users['me']!['privileged'] = true;
      expect(store.can('memes', Perm.viewChannel), isTrue);
      store.setViewAs('server', ['member']);
      expect(store.can('memes', Perm.viewChannel), isFalse);
      expect(store.canInServer('server', Perm.manageServer), isFalse);
    });

    test('previewing is judged by our real roles', () async {
      final store = await setup();
      store.setViewAs('server', ['helper']);
      // Even though the previewed helper cannot manage roles, the real owner
      // can, so changing the preview stays available.
      expect(store.canPreviewRole('server', 'mod'), isTrue);
      expect(store.canPreviewRole('server'), isTrue);
    });

    test('canPreviewRole requires real ManageRole and a lower rank', () async {
      final store = await setup(userId: 'other');
      // A plain member without ManageRole cannot preview anything.
      expect(store.canPreviewRole('server'), isFalse);
      expect(store.canPreviewRole('server', 'member'), isFalse);

      // Grant ManageRole through the mod role (rank 1).
      ((store.servers['server']!['roles'] as Map)['mod'] as Map)['permissions'] =
          {Perm.manageRole: true};
      (store.members['server']!['other']!['roles'] as List).add('mod');
      expect(store.canPreviewRole('server'), isTrue);
      // member (rank 5) and helper (rank 6) are below mod (rank 1)...
      expect(store.canPreviewRole('server', 'member'), isTrue);
      expect(store.canPreviewRole('server', 'helper'), isTrue);
      // ...but mod itself is not below our own rank.
      expect(store.canPreviewRole('server', 'mod'), isFalse);
      expect(store.canPreviewRole('server', 'missing'), isFalse);
    });

    test('role denies and allows use sparse key maps', () async {
      final store = await setup();
      store.setViewAs('server', ['helper']);
      expect(store.can('memes', Perm.viewChannel), isTrue);
      expect(store.can('staff', Perm.viewChannel), isFalse);
    });

    test('higher priority role overrides win in sparse key maps', () async {
      final store = await setup();
      store.channels['lounge'] = {
        '_id': 'lounge',
        'channel_type': 'TextChannel',
        'server': 'server',
        'name': 'lounge',
        'default_permissions': {Perm.viewChannel: false},
        'role_permissions': {
          'helper': {Perm.viewChannel: true},
          'member': {Perm.viewChannel: false},
        },
      };
      (store.servers['server']!['channels'] as List).add('lounge');

      // member (rank 5) outranks helper (rank 6), so its deny is applied last.
      store.setViewAs('server', ['helper', 'member']);
      expect(store.can('lounge', Perm.viewChannel), isFalse);
      expect(store.channelVisible('lounge'), isFalse);

      store.setViewAs('server', ['helper']);
      expect(store.can('lounge', Perm.viewChannel), isTrue);
    });

    test('the server is read only while previewing', () async {
      final store = await setup();
      expect(store.serverReadOnly('server'), isFalse);
      store.setViewAs('server', ['mod']);
      expect(store.serverReadOnly('server'), isTrue);
    });

    test('history permission follows the previewed role', () async {
      final store = await setup();
      store.channels['quiet'] = {
        '_id': 'quiet',
        'channel_type': 'TextChannel',
        'server': 'server',
        'name': 'quiet',
        'default_permissions': {Perm.readMessageHistory: false},
      };
      // The owner reads everything...
      expect(store.can('quiet', Perm.readMessageHistory), isTrue);
      // ...but the stand-in does not.
      store.setViewAs('server', ['member']);
      expect(store.can('quiet', Perm.readMessageHistory), isFalse);
    });

    test('channels in other servers are unaffected by the preview', () async {
      final store = await setup();
      store.servers['other-server'] = {
        '_id': 'other-server',
        'owner': 'me',
        'channels': ['elsewhere'],
        'default_permissions': {Perm.viewChannel: true},
      };
      store.channels['elsewhere'] = {
        '_id': 'elsewhere',
        'channel_type': 'TextChannel',
        'server': 'other-server',
        'name': 'elsewhere',
      };
      store.setViewAs('server', ['member']);
      expect(store.channelVisible('elsewhere'), isTrue);
      expect(store.serverReadOnly('other-server'), isFalse);
      expect(store.hasOwnerPrivileges('other-server'), isTrue);
      expect(store.can('elsewhere', Perm.manageServer), isTrue);
    });

    test('logout clears the active preview', () async {
      final store = await setup();
      store.setViewAs('server', ['mod']);
      // Avoid real network in tests; the logout request failure is swallowed
      // and local teardown still runs.
      store.api = _OfflineApi();
      await store.logout();
      expect(store.viewAs, isNull);
    });

    test('previewRoles are ordered lowest-to-highest priority', () async {
      final store = await setup();
      store.setViewAs('server', ['member', 'mod', 'helper']);
      final roles = store.previewRoles('server');
      expect(
        [for (final r in roles) r['_id']],
        ['helper', 'member', 'mod'],
      );
    });

    test('the api client is guarded against writes while previewing', () async {
      final store = await setup();
      expect(store.api, isA<PreviewGuardedApiClient>());
      store.setViewAs('server', ['mod']);
      await expectLater(
        store.api.post('/channels/general/messages', {'content': 'hi'}),
        throwsA(
          isA<ApiException>().having((e) => e.type, 'type', 'ViewingAsRole'),
        ),
      );
      await expectLater(
        store.api.delete('/servers/server'),
        throwsA(
          isA<ApiException>().having((e) => e.type, 'type', 'ViewingAsRole'),
        ),
      );
    });
  });

  group('rolePreviewBlocksRequest', () {
    const server = 'server';
    Json? channelById(String id) {
      if (id == 'general') {
        return {'_id': 'general', 'server': server};
      }
      if (id == 'dm') {
        return {'_id': 'dm', 'channel_type': 'DirectMessage'};
      }
      if (id == 'otherchan') {
        return {'_id': 'otherchan', 'server': 'other-server'};
      }
      return null;
    }

    Json? emojiById(String id) {
      if (id == 'serveremoji') {
        return {
          '_id': id,
          'parent': {'type': 'Server', 'id': server},
        };
      }
      if (id == 'otheremoji') {
        return {
          '_id': id,
          'parent': {'type': 'Server', 'id': 'other-server'},
        };
      }
      return null;
    }

    Json? webhookById(String id) {
      if (id == 'hook') return {'_id': id, 'channel': 'general'};
      if (id == 'otherhook') return {'_id': id, 'channel': 'otherchan'};
      return null;
    }

    bool blocks(
      String method,
      String path, [
      Object? body,
    ]) => rolePreviewBlocksRequest(
      method: method,
      path: path,
      serverId: server,
      body: body,
      channelById: channelById,
      emojiById: emojiById,
      webhookById: webhookById,
    );

    test('reads are never blocked', () {
      expect(blocks('GET', '/servers/server'), isFalse);
      expect(blocks('GET', '/channels/general/messages'), isFalse);
      expect(blocks('HEAD', '/servers/server'), isFalse);
    });

    test('server-scoped writes are blocked', () {
      expect(blocks('DELETE', '/servers/server'), isTrue);
      expect(blocks('PATCH', '/servers/server', {'name': 'x'}), isTrue);
      expect(blocks('POST', '/servers/server/channels', {'name': 'x'}), isTrue);
      expect(blocks('PUT', '/servers/server/permissions/mod'), isTrue);
      // Another server is unaffected.
      expect(blocks('DELETE', '/servers/other-server'), isFalse);
    });

    test('channel mutations follow the channel ownership', () {
      expect(blocks('POST', '/channels/general/messages', {'content': 'x'}), isTrue);
      expect(blocks('DELETE', '/channels/general'), isTrue);
      expect(blocks('POST', '/channels/otherchan/messages', {}), isFalse);
      // Unknown channels are treated conservatively as belonging to the
      // previewed server.
      expect(blocks('POST', '/channels/unknown/messages', {}), isTrue);
      // DM/group channels have no server and stay writable.
      expect(blocks('POST', '/channels/dm/messages', {'content': 'x'}), isFalse);
      // Group/DM creation is not a server mutation.
      expect(blocks('POST', '/channels/create', {'name': 'x'}), isFalse);
    });

    test('ack and search stay available even though they write/post', () {
      expect(blocks('PUT', '/channels/general/ack/msg1'), isFalse);
      expect(blocks('POST', '/channels/general/search', {'query': 'x'}), isFalse);
      expect(blocks('PUT', '/servers/server/ack'), isFalse);
    });

    test('invite deletion is blocked, joining is not', () {
      expect(blocks('DELETE', '/invites/code'), isTrue);
      expect(blocks('POST', '/invites/code'), isFalse);
    });

    test('server emoji mutations are blocked', () {
      expect(
        blocks('PUT', '/custom/emoji', {
          'parent': {'type': 'Server', 'id': server},
          'name': 'x',
        }),
        isTrue,
      );
      expect(
        blocks('PUT', '/custom/emoji', {
          'parent': {'type': 'Server', 'id': 'other-server'},
          'name': 'x',
        }),
        isFalse,
      );
      expect(blocks('DELETE', '/custom/emoji/serveremoji'), isTrue);
      expect(blocks('DELETE', '/custom/emoji/otheremoji'), isFalse);
      expect(blocks('DELETE', '/custom/emoji/unknownemoji'), isTrue);
    });

    test('webhook mutations follow the parent channel', () {
      expect(blocks('PATCH', '/webhooks/hook', {'name': 'x'}), isTrue);
      expect(blocks('DELETE', '/webhooks/otherhook'), isFalse);
      expect(blocks('DELETE', '/webhooks/unknownhook'), isTrue);
    });

    test('bot invites into the previewed server are blocked', () {
      expect(blocks('POST', '/bots/bot/invite', {'server': server}), isTrue);
      expect(
        blocks('POST', '/bots/bot/invite', {'server': 'other-server'}),
        isFalse,
      );
    });

    test('unrelated writes are not blocked', () {
      expect(blocks('POST', '/auth/session/logout'), isFalse);
      expect(blocks('PATCH', '/users/me', {'display_name': 'x'}), isFalse);
      expect(blocks('PATCH', '/users/@me', {'display_name': 'x'}), isFalse);
    });

    test('query strings do not confuse path matching', () {
      expect(blocks('DELETE', '/servers/server?x=1'), isTrue);
      expect(blocks('POST', '/channels/general/messages?x=1', {}), isTrue);
    });
  });
}
