import 'dart:async';

import 'package:dawnchat/src/api/api_client.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DelayedSendApi extends ApiClient {
  _DelayedSendApi() : super('https://example.org');

  final Completer<Map<String, dynamic>> response = Completer();

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) {
    if (method == 'POST' && path.endsWith('/messages')) {
      return response.future;
    }
    throw UnimplementedError('$method $path');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'gateway Message + MessageAppend arriving before HTTP response does not duplicate GIF message',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final store = ClientStore(settings);
      final api = _DelayedSendApi();
      store.api = api;
      store.userId = '01USER00000000000000000001';
      store.channels['ch1'] = {'_id': 'ch1', 'channel_type': 'SavedMessages'};
      store.messages['ch1'] = [];

      const gifUrl = 'https://gifbox.me/view/test-gif';
      const serverId = '01MSG000000000000000000001';
      final embed = {
        'type': 'Website',
        'url': gifUrl,
        'special': {'type': 'GIF'},
      };

      // Kick off optimistic send (HTTP response still in flight).
      final sendFuture = store.sendMessage('ch1', gifUrl);
      expect(store.messages['ch1'], hasLength(1));
      expect(store.messages['ch1']!.single['pending'], isTrue);

      // Gateway Message arrives without echoing nonce (Go backend Idempotency-Key path).
      store.handleGatewayEventForTest({
        'type': 'Message',
        '_id': serverId,
        'channel': 'ch1',
        'author': store.userId,
        'content': gifUrl,
      });
      expect(store.messages['ch1'], hasLength(1));
      expect(store.messages['ch1']!.single['_id'], serverId);

      // January embed arrives via MessageAppend before the HTTP response finishes.
      store.handleGatewayEventForTest({
        'type': 'MessageAppend',
        'id': serverId,
        'channel': 'ch1',
        'append': {
          'embeds': [embed],
        },
      });
      expect(store.messages['ch1'], hasLength(1));
      expect(store.messages['ch1']!.single['embeds'], [embed]);

      // HTTP POST response returns without embeds.
      api.response.complete({
        '_id': serverId,
        'channel': 'ch1',
        'author': store.userId,
        'content': gifUrl,
      });
      await sendFuture;

      expect(store.messages['ch1'], hasLength(1));
      expect(store.messages['ch1']!.single['_id'], serverId);
      expect(store.messages['ch1']!.single['embeds'], [embed]);
    },
  );
}
