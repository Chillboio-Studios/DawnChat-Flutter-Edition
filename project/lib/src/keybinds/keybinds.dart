import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../state/settings_store.dart';
import '../ui/widgets.dart';

/// Keyboard actions using the same wire names as the web client. Voice and
/// navigation share this one namespace and one device-global storage layout.
enum AppKeybindAction {
  navigationChannelUp('navigation_channel_up'),
  navigationChannelDown('navigation_channel_down'),
  navigationServerUp('navigation_server_up'),
  navigationServerDown('navigation_server_down'),
  chatJumpEnd('chat_jump_end'),
  chatMarkServerAsRead('chat_mark_server_as_read'),
  quickSwitch('quick_switch'),
  voiceToggleMute('voice_toggle_mute'),
  voiceToggleDeafen('voice_toggle_deafen'),
  voicePushToTalk('voice_push_to_talk'),
  voicePushToMute('voice_push_to_mute');

  const AppKeybindAction(this.wire);
  final String wire;

  bool get hold =>
      this == AppKeybindAction.voicePushToTalk ||
      this == AppKeybindAction.voicePushToMute;

  String get label => switch (this) {
    AppKeybindAction.voicePushToTalk => 'Push to talk',
    AppKeybindAction.voicePushToMute => 'Push to mute',
    AppKeybindAction.voiceToggleMute => 'Toggle mute',
    AppKeybindAction.voiceToggleDeafen => 'Toggle deafen',
    AppKeybindAction.quickSwitch => 'Quick switcher',
    AppKeybindAction.navigationChannelUp => 'Previous channel',
    AppKeybindAction.navigationChannelDown => 'Next channel',
    AppKeybindAction.navigationServerUp => 'Previous server',
    AppKeybindAction.navigationServerDown => 'Next server',
    AppKeybindAction.chatJumpEnd => 'Jump to latest messages',
    AppKeybindAction.chatMarkServerAsRead => 'Mark server as read',
  };

  IconData get icon => switch (this) {
    AppKeybindAction.voicePushToTalk => Icons.record_voice_over,
    AppKeybindAction.voicePushToMute => Icons.voice_over_off,
    AppKeybindAction.voiceToggleMute => Icons.mic_off,
    AppKeybindAction.voiceToggleDeafen => Icons.headset_off,
    AppKeybindAction.quickSwitch => Icons.search,
    AppKeybindAction.navigationChannelUp => Icons.keyboard_arrow_up,
    AppKeybindAction.navigationChannelDown => Icons.keyboard_arrow_down,
    AppKeybindAction.navigationServerUp => Icons.keyboard_double_arrow_up,
    AppKeybindAction.navigationServerDown => Icons.keyboard_double_arrow_down,
    AppKeybindAction.chatJumpEnd => Icons.vertical_align_bottom,
    AppKeybindAction.chatMarkServerAsRead => Icons.mark_chat_read_outlined,
  };
}

const editableKeybindActions = <AppKeybindAction>[
  AppKeybindAction.voicePushToTalk,
  AppKeybindAction.voicePushToMute,
  AppKeybindAction.voiceToggleMute,
  AppKeybindAction.voiceToggleDeafen,
  AppKeybindAction.quickSwitch,
  AppKeybindAction.navigationChannelUp,
  AppKeybindAction.navigationChannelDown,
  AppKeybindAction.navigationServerUp,
  AppKeybindAction.navigationServerDown,
  AppKeybindAction.chatJumpEnd,
  AppKeybindAction.chatMarkServerAsRead,
];

/// Upstream resolution order for the actions implemented by the Flutter shell.
const keybindActionPriority = <AppKeybindAction>[
  AppKeybindAction.chatMarkServerAsRead,
  AppKeybindAction.chatJumpEnd,
  AppKeybindAction.navigationServerUp,
  AppKeybindAction.navigationServerDown,
  AppKeybindAction.navigationChannelUp,
  AppKeybindAction.navigationChannelDown,
  AppKeybindAction.quickSwitch,
];

bool get macKeybindPlatform =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

List<String> defaultKeybindSequence(AppKeybindAction action, {bool? mac}) {
  final isMac = mac ?? macKeybindPlatform;
  return switch (action) {
    AppKeybindAction.navigationChannelUp => const ['Alt', 'ArrowUp'],
    AppKeybindAction.navigationChannelDown => const ['Alt', 'ArrowDown'],
    AppKeybindAction.navigationServerUp => const ['Control', 'Alt', 'ArrowUp'],
    AppKeybindAction.navigationServerDown => const [
      'Control',
      'Alt',
      'ArrowDown',
    ],
    AppKeybindAction.chatJumpEnd => const ['Escape'],
    AppKeybindAction.chatMarkServerAsRead => const ['Shift', 'Escape'],
    AppKeybindAction.quickSwitch => [if (isMac) 'Meta' else 'Control', 'k'],
    AppKeybindAction.voiceToggleMute => [
      if (isMac) 'Control' else 'Alt',
      'Shift',
      'm',
    ],
    AppKeybindAction.voiceToggleDeafen => [
      if (isMac) 'Control' else 'Alt',
      'Shift',
      'd',
    ],
    AppKeybindAction.voicePushToTalk => const [],
    AppKeybindAction.voicePushToMute => const [],
  };
}

List<String> keybindSequence(SettingsStore settings, AppKeybindAction action) =>
    settings.keybindOverride(action.wire) ?? defaultKeybindSequence(action);

String? keyModifierToken(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight) {
    return 'Control';
  }
  if (key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight) {
    return 'Meta';
  }
  if (key == LogicalKeyboardKey.altLeft || key == LogicalKeyboardKey.altRight) {
    return 'Alt';
  }
  if (key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight) {
    return 'Shift';
  }
  return null;
}

/// Stable token in the same shape as `KeyboardEvent.key` on the web.
String canonicalKeyToken(LogicalKeyboardKey key) {
  final modifier = keyModifierToken(key);
  if (modifier != null) return modifier;
  if (key == LogicalKeyboardKey.space) return 'Space';
  final label = key.keyLabel;
  if (label.length == 1) return label.toLowerCase();
  if (label.isNotEmpty) return label.replaceAll(' ', '');
  final debug = key.debugName;
  if (debug != null && debug.isNotEmpty) return debug.replaceAll(' ', '');
  return 'key${key.keyId}';
}

/// Physical token in the same shape as `KeyboardEvent.code` where Flutter
/// exposes enough information. Desktop global-hotkey code uses this so layouts
/// do not change the meaning of letter bindings.
String physicalKeyCode(PhysicalKeyboardKey key) {
  final usage = key.usbHidUsage & 0xffff;
  if (usage >= 0x04 && usage <= 0x1d) {
    return 'Key${String.fromCharCode(0x41 + usage - 0x04)}';
  }
  if (usage >= 0x1e && usage <= 0x26) return 'Digit${usage - 0x1d}';
  if (usage == 0x27) return 'Digit0';
  if (usage >= 0x3a && usage <= 0x45) return 'F${usage - 0x39}';
  return switch (usage) {
    0x29 => 'Escape',
    0x2a => 'Backspace',
    0x2b => 'Tab',
    0x2c => 'Space',
    0x28 => 'Enter',
    0x4f => 'ArrowRight',
    0x50 => 'ArrowLeft',
    0x51 => 'ArrowDown',
    0x52 => 'ArrowUp',
    _ => 'hid0x${usage.toRadixString(16)}',
  };
}

bool matchesKeybindSequenceParts(
  List<String> sequence,
  String key, {
  bool control = false,
  bool meta = false,
  bool alt = false,
  bool shift = false,
}) {
  if (sequence.isEmpty) return false;
  final normalized = key.length == 1 ? key.toLowerCase() : key;
  return sequence.every(
    (part) => switch (part) {
      'Control' => control,
      'Meta' => meta,
      'Alt' => alt,
      'Shift' => shift,
      'Space' => normalized == 'Space' || normalized == ' ',
      _ => normalized.toLowerCase() == part.toLowerCase(),
    },
  );
}

bool matchesKeybindSequence(List<String> sequence, KeyEvent event) {
  final keyboard = HardwareKeyboard.instance;
  return matchesKeybindSequenceParts(
    sequence,
    canonicalKeyToken(event.logicalKey),
    control: keyboard.isControlPressed,
    meta: keyboard.isMetaPressed,
    alt: keyboard.isAltPressed,
    shift: keyboard.isShiftPressed,
  );
}

bool keybindSequenceHasKey(List<String> sequence, LogicalKeyboardKey key) =>
    sequence.contains(canonicalKeyToken(key));

bool keybindAllowedWhileTyping(List<String> sequence) => sequence.any(
  (part) => const {'Control', 'Meta', 'Alt', 'Escape', 'Enter'}.contains(part),
);

bool keybindTypingContext() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return context.widget is EditableText ||
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

bool sameKeybindSequence(List<String> a, List<String> b) {
  if (a.isEmpty || a.length != b.length) return false;
  final keys = a.toSet();
  return b.every(keys.contains);
}

bool _exclusivePair(AppKeybindAction a, AppKeybindAction b) =>
    (a == AppKeybindAction.voicePushToTalk &&
        b == AppKeybindAction.voicePushToMute) ||
    (a == AppKeybindAction.voicePushToMute &&
        b == AppKeybindAction.voicePushToTalk);

List<AppKeybindAction> keybindConflicts(
  SettingsStore settings,
  AppKeybindAction action, {
  List<AppKeybindAction> actions = editableKeybindActions,
}) {
  final sequence = keybindSequence(settings, action);
  return [
    for (final other in actions)
      if (other != action &&
          !_exclusivePair(action, other) &&
          sameKeybindSequence(sequence, keybindSequence(settings, other)))
        other,
  ];
}

String prettyKeybindToken(String key, {bool? mac}) {
  final isMac = mac ?? macKeybindPlatform;
  return switch (key) {
    'Control' => isMac ? '⌃' : 'Ctrl',
    'Meta' => isMac ? '⌘' : 'Meta',
    'Shift' => isMac ? '⇧' : 'Shift',
    'Alt' => isMac ? '⌥' : 'Alt',
    'ArrowUp' => '↑',
    'ArrowDown' => '↓',
    'ArrowLeft' => '←',
    'ArrowRight' => '→',
    ' ' || 'Space' => 'Space',
    _ when key.length == 1 => key.toUpperCase(),
    _ => key,
  };
}

String formatKeybindSequence(
  List<String> sequence, {
  List<String>? codes,
  bool? mac,
}) {
  if (sequence.isEmpty) return tr('Not set');
  final isMac = mac ?? macKeybindPlatform;
  final labels = <String>[];
  for (var i = 0; i < sequence.length; i++) {
    var part = sequence[i];
    // Option on macOS changes the typed character. Prefer the recorded
    // physical KeyX/DigitX label in exactly that case, matching upstream.
    if (isMac &&
        sequence.contains('Alt') &&
        part.length == 1 &&
        codes != null &&
        codes.length == sequence.length) {
      final code = codes[i];
      final keyMatch = RegExp(r'^Key([A-Z])$').firstMatch(code);
      final digitMatch = RegExp(r'^Digit([0-9])$').firstMatch(code);
      if (keyMatch != null) {
        part = keyMatch.group(1)!;
      } else if (digitMatch != null) {
        part = digitMatch.group(1)!;
      }
    }
    labels.add(prettyKeybindToken(part, mac: isMac));
  }
  return labels.join(isMac ? '' : ' + ');
}

/// Whether a capture dialog currently owns keyboard input.
final ValueNotifier<bool> keybindRecording = ValueNotifier(false);
int _keybindRecordingCount = 0;

void setKeybindRecording(bool recording) {
  if (recording) {
    _keybindRecordingCount++;
  } else if (_keybindRecordingCount > 0) {
    _keybindRecordingCount--;
  }
  keybindRecording.value = _keybindRecordingCount > 0;
}

/// Focused dispatcher for press-and-release interface keybinds. Hold-to-talk
/// voice actions remain owned by VoiceKeybindController because they need key-up
/// handling and call-state gating; both systems share the same sequences,
/// matching primitives and device-global storage keys.
class KeybindDispatcher {
  KeybindDispatcher(this.settings) {
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  final SettingsStore settings;
  final _listeners = <AppKeybindAction, Set<VoidCallback>>{};
  var _disposed = false;

  VoidCallback listen(AppKeybindAction action, VoidCallback callback) {
    final listeners = _listeners.putIfAbsent(action, () => {});
    listeners.add(callback);
    return () => listeners.remove(callback);
  }

  bool _handleKey(KeyEvent event) {
    if (_disposed || keybindRecording.value) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final typing = keybindTypingContext();

    for (final action in keybindActionPriority) {
      final listeners = _listeners[action];
      if (listeners == null || listeners.isEmpty) continue;
      final sequence = keybindSequence(settings, action);
      if (!matchesKeybindSequence(sequence, event)) continue;
      if (typing && !keybindAllowedWhileTyping(sequence)) continue;
      // The composer owns Escape while a text field is active (cancel edit,
      // remove a reply/attachment, autocomplete navigation). Upstream gives
      // those contextual actions priority over chat_jump_end; suppressing the
      // global binding here preserves that ordering in Flutter's focus model.
      if (typing && action == AppKeybindAction.chatJumpEnd) continue;
      // A repeat still consumes the shortcut but must not toggle/fire again.
      if (event is! KeyRepeatEvent) {
        for (final callback in listeners.toList()) {
          callback();
        }
      }
      return true;
    }
    return false;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _listeners.clear();
  }
}

class KeybindCapture {
  const KeybindCapture(this.sequence, this.codes);
  final List<String> sequence;
  final List<String> codes;
}

Future<KeybindCapture?> showKeybindCapture(
  BuildContext context, {
  required bool allowModifierOnly,
  void Function(bool recording)? onRecordingChanged,
}) {
  onRecordingChanged?.call(true);
  setKeybindRecording(true);
  return showDialog<KeybindCapture>(
    context: context,
    builder: (_) => _KeybindCaptureDialog(allowModifierOnly: allowModifierOnly),
  ).whenComplete(() {
    setKeybindRecording(false);
    onRecordingChanged?.call(false);
  });
}

class _KeybindCaptureDialog extends StatefulWidget {
  const _KeybindCaptureDialog({required this.allowModifierOnly});
  final bool allowModifierOnly;

  @override
  State<_KeybindCaptureDialog> createState() => _KeybindCaptureDialogState();
}

class _KeybindCaptureDialogState extends State<_KeybindCaptureDialog> {
  final FocusNode _focus = FocusNode();
  String? _lastModifier;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _finish(List<String> sequence, List<String> codes) {
    Navigator.of(context).pop(KeybindCapture(sequence, codes));
  }

  void _keyEvent(KeyEvent event) {
    if (event is KeyRepeatEvent) return;
    final modifier = keyModifierToken(event.logicalKey);
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.escape) {
        Navigator.of(context).pop();
        return;
      }
      if (event.logicalKey == LogicalKeyboardKey.backspace) {
        _finish(const [], const []);
        return;
      }
      if (modifier != null) {
        _lastModifier = modifier;
        return;
      }

      final keyboard = HardwareKeyboard.instance;
      final modifiers = [
        if (keyboard.isControlPressed) 'Control',
        if (keyboard.isMetaPressed) 'Meta',
        if (keyboard.isAltPressed) 'Alt',
        if (keyboard.isShiftPressed) 'Shift',
      ];
      _lastModifier = null;
      _finish(
        [...modifiers, canonicalKeyToken(event.logicalKey)],
        [...modifiers, physicalKeyCode(event.physicalKey)],
      );
    } else if (event is KeyUpEvent &&
        widget.allowModifierOnly &&
        _lastModifier != null &&
        modifier == _lastModifier) {
      _finish([_lastModifier!], [_lastModifier!]);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Press a key')),
    content: KeyboardListener(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _keyEvent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(tr('Press a key, Escape to cancel or Backspace to clear')),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(tr('Cancel')),
      ),
    ],
  );
}

class KeybindSettingTile extends StatelessWidget {
  const KeybindSettingTile({
    super.key,
    required this.action,
    this.onRecordingChanged,
    this.actions = editableKeybindActions,
  });

  final AppKeybindAction action;
  final void Function(bool recording)? onRecordingChanged;
  final List<AppKeybindAction> actions;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final sequence = keybindSequence(settings, action);
    final codes = settings.keybindCodes(action.wire);
    final conflicts = keybindConflicts(settings, action, actions: actions);
    final changed = settings.keybindOverride(action.wire) != null;

    return CategoryButton(
      icon: Icon(action.icon),
      title: Text(tr(action.label)),
      description: conflicts.isEmpty
          ? null
          : Text(
              '${tr('Also used by')} ${conflicts.map((a) => tr(a.label)).join(', ')}',
            ),
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(formatKeybindSequence(sequence, codes: codes)),
          if (changed)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip:
                  '${tr('Reset to')} ${formatKeybindSequence(defaultKeybindSequence(action))}',
              icon: const Icon(Icons.restart_alt, size: 18),
              onPressed: () =>
                  settings.setKeybindOverride(action.wire, null, null),
            ),
        ],
      ),
      onTap: () async {
        final captured = await showKeybindCapture(
          context,
          allowModifierOnly: action.hold,
          onRecordingChanged: onRecordingChanged,
        );
        if (captured == null) return;
        settings.setKeybindOverride(
          action.wire,
          captured.sequence,
          captured.codes,
        );
      },
    );
  }
}
