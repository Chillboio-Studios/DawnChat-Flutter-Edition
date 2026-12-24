import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const uid = '01USER00000000000000000001';
const author = '01USER00000000000000000002';

Map<String, dynamic> msg(
  String channel,
  int seq, {
  List<String>? mentions,
  List<String>? roleMentions,
  Map<String, bool>? flags,
}) => {
  '_id': seq.toString().padLeft(26, '0'),
  'channel': channel,
  'author': author,
  'content': 'hello',
  'mentions': ?mentions,
  'role_mentions': ?roleMentions,
  'flags': ?flags,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ClientStore store;

  Future<void> seed({Map<String, dynamic>? server}) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    store = ClientStore(settings);
    store.userId = uid;
    store.channels['srv'] = {
      '_id': 'srv',
      'channel_type': 'TextChannel',
      'server': 'server',
      'last_message_id': null,
    };
    store.channels['dm'] = {
      '_id': 'dm',
      'channel_type': 'DirectMessage',
      'recipients': [uid, author],
      'last_message_id': null,
    };
    store.servers['server'] = server ??
        {'_id': 'server', 'owner': author, 'roles': <String, dynamic>{}};
  }

  Map<String, dynamic> event(String channel, int seq, {Map<String, dynamic>? extra}) =>
      {
        'type': 'Message',
        ...msg(channel, seq),
        ...?extra,
      };

  group('live mass-mention badging', () {
    test('@everyone flag badges for a connected user', () async {
      await seed();
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'flags': {'com.dawnchat.flags.MentionsEveryone': true},
      }));
      expect(store.mentionCount('srv'), 1);
      expect(store.isUnread('srv'), isTrue);
    });

    test('@here/@online flag badges for a connected user', () async {
      await seed();
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'flags': {'com.dawnchat.flags.MentionsOnline': true},
      }));
      expect(store.mentionCount('srv'), 1);
    });

    test('role mention badges when the user holds the role', () async {
      await seed();
      store.members['server'] = {
        uid: {'roles': ['role-a']},
      };
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'role_mentions': ['role-a'],
      }));
      expect(store.mentionCount('srv'), 1);
    });

    test('role mention does not badge without the role', () async {
      await seed();
      store.members['server'] = {
        uid: {'roles': ['role-b']},
      };
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'role_mentions': ['role-a'],
      }));
      expect(store.mentionCount('srv'), 0);
      expect(store.isUnread('srv'), isTrue);
    });

    test('plain message is unread but not a mention', () async {
      await seed();
      store.handleGatewayEventForTest(event('srv', 5));
      expect(store.isUnread('srv'), isTrue);
      expect(store.mentionCount('srv'), 0);
    });

    test('explicit mentions never double-count the same message', () async {
      await seed();
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'mentions': [uid],
        'flags': {'com.dawnchat.flags.MentionsEveryone': true},
      }));
      expect(store.mentionCount('srv'), 1);
    });
  });

  group('none-preference suppression', () {
    Future<void> muteChannelForever() async {
      store.notificationSettings.hydrate([
        {'channel': 'srv', 'preference': 'None'},
      ]);
    }

    test('none channel shows neither unread nor badges', () async {
      await seed();
      await muteChannelForever();
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'flags': {'com.dawnchat.flags.MentionsEveryone': true},
      }));
      expect(store.isMuted('srv'), isTrue);
      expect(store.isUnread('srv'), isFalse);
      expect(store.mentionCount('srv'), 0);
    });

    test('none server cascades to channels without their own row', () async {
      await seed();
      store.notificationSettings.hydrate([
        {'server': 'server', 'preference': 'None'},
      ]);
      expect(store.isMuted('srv'), isTrue);
      expect(store.isUnread('srv'), isFalse);
    });

    test('channel row beats the server none cascade', () async {
      await seed();
      store.notificationSettings.hydrate([
        {'server': 'server', 'preference': 'None'},
        {'channel': 'srv', 'preference': 'AllMessages'},
      ]);
      expect(store.isMuted('srv'), isFalse);
      store.handleGatewayEventForTest(event('srv', 5));
      expect(store.isUnread('srv'), isTrue);
    });

    test('dm set to none suppresses unread', () async {
      await seed();
      store.notificationSettings.hydrate([
        {'channel': 'dm', 'preference': 'None'},
      ]);
      expect(store.isMuted('dm'), isTrue);
      store.handleGatewayEventForTest(event('dm', 5));
      expect(store.isUnread('dm'), isFalse);
    });

    test('active timed mute still suppresses', () async {
      await seed();
      final until = DateTime.now()
          .add(const Duration(hours: 1))
          .toUtc()
          .toIso8601String();
      store.notificationSettings.hydrate([
        {'channel': 'srv', 'preference': 'Mentions', 'muted_until': until},
      ]);
      expect(store.isMuted('srv'), isTrue);
      expect(store.isUnread('srv'), isFalse);
    });

    test('isNotificationMuted treats none as the permanent mute', () async {
      await seed();
      expect(store.isNotificationMuted('channel', 'srv'), isFalse);
      await muteChannelForever();
      expect(store.isNotificationMuted('channel', 'srv'), isTrue);
    });
  });
  group('catch-up triage', () {
    test('unread dm is triaged', () async {
      await seed();
      store.handleGatewayEventForTest(event('dm', 5));
      expect(store.isCatchUpTriage(store.channels['dm']!), isTrue);
    });

    test('unread server channel without a mention is not triaged', () async {
      await seed();
      store.handleGatewayEventForTest(event('srv', 5));
      expect(store.isUnread('srv'), isTrue);
      expect(store.isCatchUpTriage(store.channels['srv']!), isFalse);
    });

    test('server channel with a mention badge is triaged', () async {
      await seed();
      store.handleGatewayEventForTest(event('srv', 5, extra: {
        'flags': {'com.dawnchat.flags.MentionsEveryone': true},
      }));
      expect(store.isCatchUpTriage(store.channels['srv']!), isTrue);
    });

    test('catchUpChannels excludes background chatter and sorts mentions first',
        () async {
      await seed();
      store.channels['srv2'] = {
        '_id': 'srv2',
        'channel_type': 'TextChannel',
        'server': 'server',
        'last_message_id': null,
      };
      // Plain unread in srv — excluded.
      store.handleGatewayEventForTest(event('srv', 5));
      // Mention in srv2 — included.
      store.handleGatewayEventForTest(event('srv2', 6, extra: {
        'flags': {'com.dawnchat.flags.MentionsEveryone': true},
      }));
      // Plain unread DM — included.
      store.handleGatewayEventForTest(event('dm', 7));
      final ids = store.catchUpChannels.map((c) => c['_id']).toList();
      expect(ids, isNot(contains('srv')));
      expect(ids, containsAll(['srv2', 'dm']));
      // Mention-carrying channel outranks the plain DM.
      expect(ids.indexOf('srv2'), lessThan(ids.indexOf('dm')));
    });
  });
}
