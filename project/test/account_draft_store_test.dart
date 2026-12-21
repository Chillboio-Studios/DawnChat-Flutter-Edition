import 'dart:typed_data';

import 'package:dawnchat/src/state/account_draft_store.dart';
import 'package:dawnchat/src/state/draft_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('restored attachments keep their original size metadata', () {
    final drafts = DraftStore();
    drafts.setText('channel-a', 'hello');
    drafts.addFile(
      'channel-a',
      DraftFile(
        id: 'file-a',
        name: 'image.png',
        mime: 'image/png',
        bytes: Uint8List.fromList(const [1, 2, 3, 4]),
        spoiler: true,
      ),
    );

    final exported = drafts.exportDrafts();
    final restored = DraftStore()..importDrafts(exported);
    final file = restored.filesFor('channel-a').single;

    expect(file.restored, isTrue);
    expect(file.bytes, isEmpty);
    expect(file.displaySize, 4);
    expect(file.spoiler, isTrue);

    final roundTrip = restored.exportDrafts();
    final files = (roundTrip['channel-a'] as Map)['f'] as List;
    expect((files.single as Map)['z'], 4);
  });

  test('bulk pruning removes only drafts for dead channels', () {
    final drafts = DraftStore();
    drafts.setText('live', 'keep');
    drafts.setText('dead', 'drop');

    drafts.pruneChannels((channelId) => channelId == 'live');

    expect(drafts.textFor('live'), 'keep');
    expect(drafts.textFor('dead'), isEmpty);
    expect(drafts.exportDrafts().keys, ['live']);
  });

  test('account facade exposes and clears scoped draft channel ids', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await settings.addSession(null, 'token-a', 'session-a', 'user-a');
    final drafts = AccountDraftStore(settings);
    addTearDown(drafts.dispose);

    drafts.setText('channel-a', 'draft for a');
    drafts.setText('channel-b', 'draft for b');

    expect(drafts.draftChannels, {'channel-a', 'channel-b'});

    drafts.dropChannel('channel-a');

    expect(drafts.draftChannels, {'channel-b'});
    expect(drafts.textFor('channel-a'), isEmpty);
    expect(drafts.textFor('channel-b'), 'draft for b');
  });

  test('account drafts persist per account and survive switching', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await settings.addSession(null, 'token-a', 'session-a', 'user-a');
    final scopeA = settings.accountScope!;
    final drafts = AccountDraftStore(settings);
    addTearDown(drafts.dispose);

    final initialVersion = drafts.scopeVersion;
    drafts.setText('channel-a', 'draft for a');
    settings.holdActiveSession(null);
    await settings.flushStorage();
    expect(drafts.scopeVersion, greaterThan(initialVersion));

    await settings.addSession(null, 'token-b', 'session-b', 'user-b');
    expect(drafts.textFor('channel-a'), isEmpty);
    drafts.setText('channel-a', 'draft for b');

    await settings.activateSession(null, 'user-a');
    expect(drafts.textFor('channel-a'), 'draft for a');
    final persisted = settings.accountValueFor<Map>(scopeA, 'draft.channels');
    expect((persisted?['channel-a'] as Map?)?['t'], 'draft for a');

    await settings.activateSession(null, 'user-b');
    expect(drafts.textFor('channel-a'), 'draft for b');
  });

  test('drafts typed during the transient null scope are adopted on resolve', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await settings.addSession(null, 'token-a', 'session-a', 'user-a');
    final scopeA = settings.accountScope!;
    final drafts = AccountDraftStore(settings);
    addTearDown(drafts.dispose);

    drafts.setText('channel-a', 'before the switch');
    // The account switch transiently leaves no active scope; the composer
    // is still on screen and the user keeps typing.
    settings.holdActiveSession(null);
    expect(settings.accountScope, isNull);
    drafts.setText('channel-a', 'typed mid-switch');
    drafts.setText('channel-new', 'new channel mid-switch');

    await settings.activateSession(null, 'user-a');
    // Nothing was dropped: both the overwritten channel and the new channel
    // are visible again under the resolved account.
    expect(drafts.textFor('channel-a'), 'typed mid-switch');
    expect(drafts.textFor('channel-new'), 'new channel mid-switch');

    await settings.flushStorage();
    // Defer the debounced write.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await settings.flushStorage();
    final persisted = settings.accountValueFor<Map>(scopeA, 'draft.channels');
    expect((persisted?['channel-a'] as Map?)?['t'], 'typed mid-switch');
    expect((persisted?['channel-new'] as Map?)?['t'], 'new channel mid-switch');
  });
}
