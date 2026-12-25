import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeApi extends ApiClient {
  _FakeApi() : super('https://example.org');

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async {
    if (path == '/sync/unreads') return <dynamic>[];
    throw UnimplementedError(path);
  }

  @override
  Future<dynamic> post(String path, [Object? body]) async {
    if (path == '/sync/settings/fetch') return <String, dynamic>{};
    throw UnimplementedError(path);
  }
}

Map<String, dynamic> _fullReady() => {
  'type': 'Ready',
  'resume_token': 'token-one',
  'users': const <dynamic>[],
  'servers': const <dynamic>[
    {'_id': 'srv1', 'name': 'Test Server'},
  ],
  'channels': const <dynamic>[
    {'_id': 'ch1', 'server': 'srv1', 'name': 'general'},
  ],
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    store = ClientStore(settings);
    store.api = _FakeApi();
  });

  group('buildGatewayUrl', () {
    test('opts into resumable sessions and omits resume without a token', () {
      final url = ClientStore.buildGatewayUrl(
        'wss://events.example.org',
        'session-token',
        'ready=users',
        null,
      );
      expect(url, contains('resumable=1'));
      expect(url, isNot(contains('&resume=')));
      expect(url, contains('token=session-token'));
    });

    test('includes the encoded resume token when present', () {
      final url = ClientStore.buildGatewayUrl(
        'wss://events.example.org',
        'session-token',
        'ready=users',
        'tok/+/=',
      );
      expect(url, contains('&resume=tok%2F%2B%2F%3D'));
    });
  });

  group('resumed Ready', () {
    test('does not replace state the client already holds', () async {
      store.userId = 'user1';
      store.handleGatewayEventForTest(_fullReady());
      await _flush();
      expect(store.servers.containsKey('srv1'), isTrue);
      expect(store.channels.containsKey('ch1'), isTrue);

      // The server now resumes the session: the payload is minimal because
      // the replayed events carry every change since the disconnect.
      store.handleGatewayEventForTest({
        'type': 'Ready',
        'resumed': true,
        'resume_token': 'token-two',
      });
      await _flush();

      expect(
        store.servers['srv1'],
        isNotNull,
        reason: 'resumed Ready must not wipe server state',
      );
      expect(store.channels['ch1'], isNotNull);
      expect(store.ready, isTrue);
    });

    test('full Ready without resumed still replaces state normally', () async {
      store.userId = 'user1';
      store.handleGatewayEventForTest(_fullReady());
      await _flush();
      expect(store.servers.containsKey('srv1'), isTrue);

      // A full fallback Ready (expired or cross-pod zombie) is authoritative:
      // everything it omits is gone.
      store.handleGatewayEventForTest({
        'type': 'Ready',
        'resume_token': 'token-three',
        'users': const <dynamic>[],
        'servers': const <dynamic>[],
        'channels': const <dynamic>[
          {'_id': 'ch2', 'name': 'dm'},
        ],
        'members': const <dynamic>[],
        'emojis': const <dynamic>[],
      });
      await _flush();

      expect(store.channels.containsKey('ch2'), isTrue);
      // The state replacement loop runs — collections reflect the new
      // payload rather than being wiped or skipped.
      expect(store.ready, isTrue);
    });
  });
}
