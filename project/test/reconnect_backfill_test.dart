import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// History-endpoint fake with ULID-ordered paging, extended with the sync
/// endpoints a Ready fires so nothing reaches for the network.
class _FakeApi extends ApiClient {
  _FakeApi() : super('https://example.org');

  final Map<String, List<Map<String, dynamic>>> data = {};

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/sync/unreads') return <dynamic>[];
    final match = RegExp(r'^/channels/([^/]+)/messages$').firstMatch(path);
    if (match == null) throw UnimplementedError(path);
    final all = (data[match.group(1)] ?? const []).toList()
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
    return {'messages': window.toList(), 'users': const <dynamic>[]};
  }

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    if (path == '/sync/settings/fetch') return <String, dynamic>{};
    throw UnimplementedError(path);
  }
}

Map<String, dynamic> _msg(String channel, int seq) => {
  '_id': seq.toString().padLeft(26, '0'),
  'channel': channel,
  'author': 'someone',
  'content': 'message $seq',
};

Map<String, dynamic> _ready() => {
  'type': 'Ready',
  'users': const <dynamic>[],
  'servers': const <dynamic>[],
  'channels': const <dynamic>[],
  'members': const <dynamic>[],
  'emojis': const <dynamic>[],
};

Future<void> _flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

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

  test('reconnect Ready backfills events missed while disconnected', () async {
    // Channel history as the client saw it before the disconnect: 1-10.
    api.data['c'] = [for (var i = 1; i <= 10; i++) _msg('c', i)];
    await store.loadMessages('c', limit: 50);
    expect(store.messages['c'], hasLength(10));

    // First Ready of the generation — no backfill expected from it.
    store.handleGatewayEventForTest(_ready());
    expect(store.ready, isTrue);

    // While the socket was down the server accepted 11-15, but their events
    // never reached this client.
    api.data['c'] = [for (var i = 1; i <= 15; i++) _msg('c', i)];

    // Reconnect: the repeated Ready must trigger the gap fill.
    store.handleGatewayEventForTest(_ready());
    await _flush();

    final ids = store.messages['c']!.map((m) => m['_id']).toList();
    expect(store.messages['c'], hasLength(15));
    expect(ids, contains(_msg('c', 15)['_id']));
    // Contiguous order, no duplicates.
    expect(ids.toSet(), hasLength(15));
  });

  test('first Ready of a generation does not backfill', () async {
    api.data['c'] = [for (var i = 1; i <= 10; i++) _msg('c', i)];
    await store.loadMessages('c', limit: 50);
    expect(store.ready, isFalse);
    store.handleGatewayEventForTest(_ready());
    await _flush();
    // Nothing to prove either way beyond no crash and no duplication.
    expect(store.messages['c'], hasLength(10));
  });

  test('backfill walks multiple pages when the gap exceeds one page', () async {
    api.data['c'] = [for (var i = 1; i <= 10; i++) _msg('c', i)];
    await store.loadMessages('c', limit: 50);
    // A long disconnect: 120 newer messages exist server-side.
    api.data['c'] = [for (var i = 1; i <= 130; i++) _msg('c', i)];
    await store.backfillAfterReconnectForTest();
    expect(store.messages['c'], hasLength(130));
  });

  test('detached windows are not backfilled', () async {
    api.data['c'] = [for (var i = 1; i <= 100; i++) _msg('c', i)];
    await store.loadMessages('c', limit: 50);
    // A jumped/scrolled window is deliberately non-contiguous: appending the
    // live edge would fabricate continuity, so the backfill must skip it.
    store.detached.add('c');
    final before = store.messages['c']!.length;
    await store.backfillAfterReconnectForTest();
    expect(store.messages['c'], hasLength(before));
  });
}
