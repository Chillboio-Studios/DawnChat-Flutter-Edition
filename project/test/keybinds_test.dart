import 'package:dawnchat/src/keybinds/keybinds.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an empty sequence never matches', () {
    expect(matchesKeybindSequenceParts(const [], 'a'), isFalse);
  });

  test('shifted letters still match their lower-case key', () {
    expect(
      matchesKeybindSequenceParts(
        const ['Alt', 'Shift', 'm'],
        'M',
        alt: true,
        shift: true,
      ),
      isTrue,
    );
  });

  test('default navigation sequences match upstream', () {
    expect(
      defaultKeybindSequence(AppKeybindAction.navigationChannelUp, mac: false),
      const ['Alt', 'ArrowUp'],
    );
    expect(
      defaultKeybindSequence(AppKeybindAction.navigationServerDown, mac: false),
      const ['Control', 'Alt', 'ArrowDown'],
    );
    expect(
      defaultKeybindSequence(AppKeybindAction.quickSwitch, mac: false),
      const ['Control', 'k'],
    );
    expect(
      defaultKeybindSequence(AppKeybindAction.quickSwitch, mac: true),
      const ['Meta', 'k'],
    );
  });

  test('formats sequences for display including mac physical letters', () {
    expect(
      formatKeybindSequence(const ['Alt', 'Shift', 'm'], mac: false),
      'Alt + Shift + M',
    );
    expect(
      formatKeybindSequence(const ['Control', 'Shift', 'd'], mac: true),
      '⌃⇧D',
    );
    expect(formatKeybindSequence(const [' '], mac: false), 'Space');
    expect(
      formatKeybindSequence(
        const ['Shift', 'Alt', '∂'],
        codes: const ['Shift', 'Alt', 'KeyD'],
        mac: true,
      ),
      '⇧⌥D',
    );
  });

  test('sequences match regardless of order but not when unbound', () {
    expect(
      sameKeybindSequence(
        const ['Shift', 'Alt', 'm'],
        const ['Alt', 'Shift', 'm'],
      ),
      isTrue,
    );
    expect(
      sameKeybindSequence(const ['Alt', 'm'], const ['Alt', 'Shift', 'm']),
      isFalse,
    );
    expect(sameKeybindSequence(const [], const []), isFalse);
  });

  test('push to talk and push to mute may share a key', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    settings.setKeybindOverride('voice_push_to_talk', const ['`'], const ['`']);
    settings.setKeybindOverride('voice_push_to_mute', const ['`'], const ['`']);
    settings.setKeybindOverride('voice_toggle_mute', const ['`'], const ['`']);

    expect(
      keybindConflicts(settings, AppKeybindAction.voicePushToTalk),
      isNot(contains(AppKeybindAction.voicePushToMute)),
    );
    expect(
      keybindConflicts(settings, AppKeybindAction.voicePushToTalk),
      contains(AppKeybindAction.voiceToggleMute),
    );
  });

  test('general overrides use the shared device-global storage keys', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    expect(
      keybindSequence(settings, AppKeybindAction.quickSwitch),
      defaultKeybindSequence(AppKeybindAction.quickSwitch),
    );
    settings.setKeybindOverride(
      'quick_switch',
      const ['Control', 'j'],
      const ['Control', 'KeyJ'],
    );
    expect(keybindSequence(settings, AppKeybindAction.quickSwitch), const [
      'Control',
      'j',
    ]);
    expect(settings.keybindCodes('quick_switch'), const ['Control', 'KeyJ']);
    settings.setKeybindOverride('quick_switch', null, null);
    expect(settings.keybindOverride('quick_switch'), isNull);
    expect(settings.keybindCodes('quick_switch'), isNull);
  });
}
