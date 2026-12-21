import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/ui/channel/message_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal message-endpoint fake implementing before/after/limit paging over
/// lexicographically sortable ids, mirroring the server's ULID ordering.
class _FakeApi extends ApiClient {
  _FakeApi() : super('https://example.org');

  final Map<String, List<Map<String, dynamic>>> data = {};

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    final match = RegExp(r'^/channels/([^/]+)/messages$').firstMatch(path);
    if (match == null) throw UnimplementedError(path);
    final all = (data[match.group(1)] ?? const [])
        .toList()
      ..sort((a, b) => (a['_id'] as String).compareTo(b['_id'] as String));
    final limit = (query?['limit'] as num?)?.toInt() ?? 50;
    final before = query?['before'] as String?;
    final after = query?['after'] as String?;
    Iterable<Map<String, dynamic>> window = all;
    if (before != null) {
      window = window.where((m) => (m['_id'] as String).compareTo(before) < 0);
      window = window.toList().reversed.take(limit).toList().reversed;
    } else if (after != null) {
      window = window.where((m) => (m['_id'] as String).compareTo(after) > 0);
      window = window.take(limit);
    } else {
      window = window.toList().reversed.take(limit).toList().reversed;
    }
    return {
      'messages': window.toList(),
      'users': const <dynamic>[],
    };
  }
}

Map<String, dynamic> _msg(String channel, int seq) => {
  '_id': seq.toString().padLeft(26, '0'),
  'channel': channel,
  'author': 'someone',
  'content': 'message $seq',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ClientStore store;
  late _FakeApi api;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    store = ClientStore(settings);
    api = _FakeApi();
    store.api = api;
  });

  test(
    'small merged preview window is not mistaken for conversation start',
    () async {
      api.data['c'] = [for (var i = 1; i <= 100; i++) _msg('c', i)];

      // Catch-up deck prefetch: full page of 5 newest messages.
      final preview = await store.loadMessages('c', limit: 5);
      expect(preview, hasLength(5));
      expect(store.messages['c'], hasLength(5));
      expect(store.reachedConversationStart.contains('c'), isFalse);

      // The initial-load top-up (30 newest) is a full page too: still no proof.
      final initial = await store.loadMessages('c', limit: 30);
      expect(initial, hasLength(30));
      expect(store.messages['c'], hasLength(30));
      expect(store.reachedConversationStart.contains('c'), isFalse);

      // Paging backwards beyond the cached oldest eventually returns a short
      // page — the first positive proof of conversation start.
      var oldest = store.messages['c']!.first['_id'] as String;
      var got = await store.loadMessages('c', before: oldest, limit: 50);
      expect(got, hasLength(50));
      expect(store.reachedConversationStart.contains('c'), isFalse);
      oldest = store.messages['c']!.first['_id'] as String;
      got = await store.loadMessages('c', before: oldest, limit: 50);
      expect(got, hasLength(20));
      expect(store.reachedConversationStart.contains('c'), isTrue);
    },
  );

  test('short newest-first page proves conversation start', () async {
    api.data['c'] = [for (var i = 1; i <= 3; i++) _msg('c', i)];
    final got = await store.loadMessages('c', limit: 5);
    expect(got, hasLength(3));
    expect(store.reachedConversationStart.contains('c'), isTrue);
  });

  test('replace clears a stale conversation-start proof', () async {
    api.data['c'] = [for (var i = 1; i <= 3; i++) _msg('c', i)];
    await store.loadMessages('c', limit: 5);
    expect(store.reachedConversationStart.contains('c'), isTrue);

    // A jump elsewhere in the channel replaces the window; the proof no
    // longer applies to the fresh window unless the new page re-proves it.
    api.data['c'] = [for (var i = 1; i <= 100; i++) _msg('c', i)];
    await store.loadMessages('c', nearby: 'x', limit: 50, replace: true);
    expect(store.reachedConversationStart.contains('c'), isFalse);
  });

  test('newest-end trim keeps pending and failed rows', () {
    final list = <Json>[
      for (var i = 1; i <= 10; i++) _msg('c', i),
      {'_id': 'nonce-1', 'pending': true, 'content': 'sending'},
      {'_id': 'nonce-2', 'failed': true, 'content': 'failed'},
    ];
    trimNewestEndExcludingUnsent(list, 4);
    expect(list, hasLength(8));
    expect(list.any((m) => m['pending'] == true), isTrue);
    expect(list.any((m) => m['failed'] == true), isTrue);
    // The four newest non-unsent rows (seq 7-10) are gone; seq 6 survives.
    expect(list.any((m) => m['_id'] == '6'.padLeft(26, '0')), isTrue);
    expect(list.any((m) => m['_id'] == '7'.padLeft(26, '0')), isFalse);
  });

  test('newest-end trim skips unsent rows but still trims regular ones', () {
    final list = <Json>[
      _msg('c', 1),
      {'_id': 'nonce-1', 'pending': true, 'content': 'sending'},
      {'_id': 'nonce-2', 'failed': true, 'content': 'failed'},
    ];
    trimNewestEndExcludingUnsent(list, 2);
    // Only one regular row exists to trim; both unsent rows survive.
    expect(list, hasLength(2));
    expect(list.every((m) => m['pending'] == true || m['failed'] == true),
        isTrue);
  });
}
