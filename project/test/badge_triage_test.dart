import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ClientStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    store = ClientStore(settings);
  });

  void addChannel(String id, String type) {
    store.channels[id] = {
      '_id': id,
      'channel_type': type,
      'last_message_id': 'zzzzzzzzzzzzzzzzzzzzzzzzzz',
    };
  }

  void markUnread(String id, {List<String> mentions = const []}) {
    store.unreads[id] = {
      '_id': {'channel': id, 'user': 'me'},
      'last_id': null,
      'unread': true,
      'mentions': mentions,
    };
  }

  test('plain server-channel unreads do not count towards badges', () {
    addChannel('srvchan', 'Text');
    markUnread('srvchan');
    expect(store.isUnread('srvchan'), isTrue);
    expect(store.unreadChannelCount, 0);
  });

  test('DM and group unreads count towards badges', () {
    addChannel('dm', 'DirectMessage');
    addChannel('grp', 'Group');
    markUnread('dm');
    markUnread('grp');
    expect(store.unreadChannelCount, 2);
  });

  test('server channels count when they pinged you', () {
    addChannel('srvchan', 'Text');
    markUnread('srvchan', mentions: ['0000000000000000000000000a']);
    expect(store.unreadChannelCount, 1);
  });

  test('saved-messages noise never counts', () {
    addChannel('saved', 'SavedMessages');
    markUnread('saved');
    expect(store.unreadChannelCount, 0);
  });
}
