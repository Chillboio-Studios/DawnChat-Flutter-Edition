import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../state/settings_store.dart';
import '../ui/widgets.dart';
import 'voice_keybinds_window_stub.dart'
    if (dart.library.io) 'voice_keybinds_window_io.dart';

/// Voice keybind actions, using the same wire names as the web client.
enum VoiceKeybindAction {
  toggleMute('voice_toggle_mute'),
  toggleDeafen('voice_toggle_deafen'),
  pushToTalk('voice_push_to_talk'),
  pushToMute('voice_push_to_mute');

  const VoiceKeybindAction(this.wire);
  final String wire;

  bool get hold =>
      this == VoiceKeybindAction.pushToTalk ||
      this == VoiceKeybindAction.pushToMute;

  String get label => switch (this) {
    VoiceKeybindAction.pushToTalk => 'Push to talk',
    VoiceKeybindAction.pushToMute => 'Push to mute',
    VoiceKeybindAction.toggleMute => 'Toggle mute',
    VoiceKeybindAction.toggleDeafen => 'Toggle deafen',
  };

  IconData get icon => switch (this) {
    VoiceKeybindAction.pushToTalk => Icons.record_voice_over,
    VoiceKeybindAction.pushToMute => Icons.voice_over_off,
    VoiceKeybindAction.toggleMute => Icons.mic_off,
    VoiceKeybindAction.toggleDeafen => Icons.headset_off,
  };
}

bool get voiceKeybindsSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS);

List<String> defaultVoiceKeybindSequence(VoiceKeybindAction action) {
  final mac = defaultTargetPlatform == TargetPlatform.macOS;
  return switch (action) {
    VoiceKeybindAction.toggleMute => [
      if (mac) 'Control' else 'Alt',
      'Shift',
      'm',
    ],
    VoiceKeybindAction.toggleDeafen => [
      if (mac) 'Control' else 'Alt',
      'Shift',
      'd',
    ],
    VoiceKeybindAction.pushToTalk => const [],
    VoiceKeybindAction.pushToMute => const [],
  };
}

List<String> voiceKeybindSequence(
  SettingsStore settings,
  VoiceKeybindAction action,
) =>
    settings.keybindOverride(action.wire) ??
    defaultVoiceKeybindSequence(action);

String? voiceModifierToken(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight) {
    return 'Control';
  }
  if (key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight) {
    return 'Meta';
  }
  if (key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight) {
    return 'Alt';
  }
  if (key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight) {
    return 'Shift';
  }
  return null;
}

String canonicalVoiceKeyToken(LogicalKeyboardKey key) {
  final modifier = voiceModifierToken(key);
  if (modifier != null) return modifier;
  if (key == LogicalKeyboardKey.space) return 'Space';
  final label = key.keyLabel;
  if (label.length == 1) return label.toLowerCase();
  if (label.isNotEmpty) return label.replaceAll(' ', '');
  final debug = key.debugName;
  if (debug != null && debug.isNotEmpty) return debug.replaceAll(' ', '');
  return 'key${key.keyId}';
}

String physicalVoiceKeyCode(PhysicalKeyboardKey key) {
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

String _prettyKey(String key) => switch (key) {
  'Control' => 'Ctrl',
  'Meta' => defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : 'Meta',
  'Shift' => 'Shift',
  'Alt' => defaultTargetPlatform == TargetPlatform.macOS ? '⌥' : 'Alt',
  'ArrowUp' => '↑',
  'ArrowDown' => '↓',
  'ArrowLeft' => '←',
  'ArrowRight' => '→',
  ' ' || 'Space' => 'Space',
  _ when key.length == 1 => key.toUpperCase(),
  _ => key,
};

String formatVoiceKeybind(List<String> sequence) =>
    sequence.isEmpty ? tr('Not set') : sequence.map(_prettyKey).join(' + ');

bool sameVoiceKeybind(List<String> a, List<String> b) {
  if (a.isEmpty || a.length != b.length) return false;
  final keys = a.toSet();
  return b.every(keys.contains);
}

List<VoiceKeybindAction> voiceKeybindConflicts(
  SettingsStore settings,
  VoiceKeybindAction action,
) {
  final sequence = voiceKeybindSequence(settings, action);
  return [
    for (final other in VoiceKeybindAction.values)
      if (other != action &&
          !(action.hold && other.hold) &&
          sameVoiceKeybind(sequence, voiceKeybindSequence(settings, other)))
        other,
  ];
}

/// Watches desktop keyboard events while the app is focused and forwards voice
/// keybinds to the current call. Flutter has no cross-platform global hotkey
/// API; desktop focus loss still releases held keys through the window listener.
class VoiceKeybindController {
  VoiceKeybindController(
    this.settings, {
    required bool Function() inCall,
    required bool Function() pushToTalkMode,
    required bool Function() canSpeak,
    required bool Function() canListen,
    required void Function(bool held) setPushToTalk,
    required void Function(bool held) setPushToMute,
    required Future<void> Function() toggleMute,
    required Future<void> Function() toggleDeafen,
  }) : _inCall = inCall,
       _pushToTalkMode = pushToTalkMode,
       _canSpeak = canSpeak,
       _canListen = canListen,
       _setPushToTalk = setPushToTalk,
       _setPushToMute = setPushToMute,
       _toggleMute = toggleMute,
       _toggleDeafen = toggleDeafen {
    if (!voiceKeybindsSupported) return;
    HardwareKeyboard.instance.addHandler(_handleKey);
    registerVoiceWindowBlur(releaseAll);
  }

  final SettingsStore settings;
  final bool Function() _inCall;
  final bool Function() _pushToTalkMode;
  final bool Function() _canSpeak;
  final bool Function() _canListen;
  final void Function(bool held) _setPushToTalk;
  final void Function(bool held) _setPushToMute;
  final Future<void> Function() _toggleMute;
  final Future<void> Function() _toggleDeafen;
  final Map<VoiceKeybindAction, List<String>> _held = {};
  bool _recording = false;

  void setRecording(bool recording) {
    _recording = recording;
    if (recording) releaseAll();
  }

  void releaseAll() {
    for (final entry in _held.entries.toList()) {
      switch (entry.key) {
        case VoiceKeybindAction.pushToTalk:
          _setPushToTalk(false);
        case VoiceKeybindAction.pushToMute:
          _setPushToMute(false);
        default:
      }
    }
    _held.clear();
  }

  bool _matches(List<String> sequence, KeyEvent event) {
    if (sequence.isEmpty) return false;
    final keyboard = HardwareKeyboard.instance;
    final token = canonicalVoiceKeyToken(event.logicalKey);
    return sequence.every((part) => switch (part) {
      'Control' => keyboard.isControlPressed,
      'Meta' => keyboard.isMetaPressed,
      'Alt' => keyboard.isAltPressed,
      'Shift' => keyboard.isShiftPressed,
      _ => token == part,
    });
  }

  bool _sequenceHasKey(List<String> sequence, LogicalKeyboardKey key) =>
      sequence.contains(canonicalVoiceKeyToken(key));

  bool _typingContext() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _allowedWhileTyping(List<String> sequence) => sequence.any(
    (part) => const {'Control', 'Meta', 'Alt', 'Escape', 'Enter'}.contains(
      part,
    ),
  );

  bool _handleKey(KeyEvent event) {
    if (_recording || !_inCall()) return false;
    if (event is KeyUpEvent) {
      final token = canonicalVoiceKeyToken(event.logicalKey);
      for (final entry in _held.entries.toList()) {
        if (!entry.value.contains(token)) continue;
        _held.remove(entry.key);
        switch (entry.key) {
          case VoiceKeybindAction.pushToTalk:
            _setPushToTalk(false);
          case VoiceKeybindAction.pushToMute:
            _setPushToMute(false);
          default:
        }
      }
      return false;
    }
    if (event is! KeyDownEvent) return false;

    VoiceKeybindAction? best;
    var bestLength = 0;
    var bestHold = false;
    List<String>? bestSequence;

    void consider(VoiceKeybindAction action, bool hold) {
      final sequence = voiceKeybindSequence(settings, action);
      if (sequence.isEmpty) return;
      if (hold && !_sequenceHasKey(sequence, event.logicalKey)) return;
      if (!_matches(sequence, event)) return;
      if (!hold && _typingContext() && !_allowedWhileTyping(sequence)) return;
      if (sequence.length > bestLength ||
          (sequence.length == bestLength && hold && !bestHold)) {
        best = action;
        bestLength = sequence.length;
        bestHold = hold;
        bestSequence = List<String>.unmodifiable(sequence);
      }
    }

    consider(VoiceKeybindAction.toggleMute, false);
    consider(VoiceKeybindAction.toggleDeafen, false);
    consider(
      _pushToTalkMode()
          ? VoiceKeybindAction.pushToTalk
          : VoiceKeybindAction.pushToMute,
      true,
    );

    final action = best;
    if (action == null) return false;
    if (bestHold) {
      if (!_held.containsKey(action)) {
        _held[action] = bestSequence!;
        if (action == VoiceKeybindAction.pushToTalk) {
          _setPushToTalk(true);
        } else {
          _setPushToMute(true);
        }
      }
      return !_typingContext();
    }

    switch (action) {
      case VoiceKeybindAction.toggleMute:
        if (_canSpeak()) _toggleMute();
      case VoiceKeybindAction.toggleDeafen:
        if (_canListen()) _toggleDeafen();
      default:
    }
    return true;
  }

  void dispose() {
    releaseAll();
    if (!voiceKeybindsSupported) return;
    HardwareKeyboard.instance.removeHandler(_handleKey);
    unregisterVoiceWindowBlur(releaseAll);
  }
}

class VoiceKeybindCapture {
  const VoiceKeybindCapture(this.sequence, this.codes);
  final List<String> sequence;
  final List<String> codes;
}

Future<VoiceKeybindCapture?> showVoiceKeybindCapture(
  BuildContext context, {
  required VoiceKeybindController controller,
  required bool allowModifierOnly,
}) async {
  controller.setRecording(true);
  try {
    return await showDialog<VoiceKeybindCapture>(
      context: context,
      builder: (_) =>
          _VoiceKeybindCaptureDialog(allowModifierOnly: allowModifierOnly),
    );
  } finally {
    controller.setRecording(false);
  }
}

class _VoiceKeybindCaptureDialog extends StatefulWidget {
  const _VoiceKeybindCaptureDialog({required this.allowModifierOnly});
  final bool allowModifierOnly;

  @override
  State<_VoiceKeybindCaptureDialog> createState() =>
      _VoiceKeybindCaptureDialogState();
}

class _VoiceKeybindCaptureDialogState
    extends State<_VoiceKeybindCaptureDialog> {
  final FocusNode _focus = FocusNode();
  String? _lastModifier;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _finish(List<String> sequence, List<String> codes) {
    Navigator.of(context).pop(VoiceKeybindCapture(sequence, codes));
  }

  void _keyEvent(KeyEvent event) {
    if (event is KeyRepeatEvent) return;
    final modifier = voiceModifierToken(event.logicalKey);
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
        [...modifiers, canonicalVoiceKeyToken(event.logicalKey)],
        [...modifiers, physicalVoiceKeyCode(event.physicalKey)],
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
        child: Text(
          tr('Press a key, Escape to cancel or Backspace to clear'),
        ),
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

class VoiceKeybindSettingTile extends StatelessWidget {
  const VoiceKeybindSettingTile({
    super.key,
    required this.action,
    required this.controller,
  });

  final VoiceKeybindAction action;
  final VoiceKeybindController controller;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final sequence = voiceKeybindSequence(settings, action);
    final conflicts = voiceKeybindConflicts(settings, action);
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
          Text(formatVoiceKeybind(sequence)),
          if (changed)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip:
                  '${tr('Reset to')} ${formatVoiceKeybind(defaultVoiceKeybindSequence(action))}',
              icon: const Icon(Icons.restart_alt, size: 18),
              onPressed: () => settings.setKeybindOverride(
                action.wire,
                null,
                null,
              ),
            ),
        ],
      ),
      onTap: () async {
        final captured = await showVoiceKeybindCapture(
          context,
          controller: controller,
          allowModifierOnly: action.hold,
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
