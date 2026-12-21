import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ClientStore> makeStore() async {
    SharedPreferences.setMockInitialValues({});
    final store = ClientStore(await SettingsStore.load())..userId = 'me';
    store.servers['s'] = {
      '_id': 's',
      'owner': 'me',
      'roles': {
        // Legacy/imported role without a numeric rank.
        'unranked': {'name': 'Unranked'},
        'stringy': {'name': 'Stringy', 'rank': '5'},
        'ranked': {'name': 'Ranked', 'rank': 5},
      },
    };
    return store;
  }

  test('server owner can manage unranked legacy roles', () async {
    final store = await makeStore();
    expect(store.canManageServerRole('s', 'unranked'), isTrue);
    expect(store.canManageServerRole('s', 'ranked'), isTrue);
  });

  test('non-owner still cannot manage unranked roles', () async {
    final store = await makeStore();
    store.servers['s']!['owner'] = 'someone-else';
    store.members['s'] = {
      'me': {
        'roles': ['ranked'],
      },
    };
    expect(store.canManageServerRole('s', 'unranked'), isFalse);
    // Same-rank roles are locked; only strictly-below ranks are manageable.
    expect(store.canManageServerRole('s', 'ranked'), isFalse);
    // String-encoded ranks are parsed defensively: rank 10 is below own 5.
    store.servers['s']!['roles']['stringy'] = {'name': 'Stringy', 'rank': '10'};
    expect(store.canManageServerRole('s', 'stringy'), isTrue);
  });
}
