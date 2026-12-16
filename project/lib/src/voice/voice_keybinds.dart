import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../keybinds/keybinds.dart';
import '../state/settings_store.dart';
import 'voice_keybinds_window_stub.dart'
    if (dart.library.io) 'voice_keybinds_window_io.dart';

/// Voice keybind actions, using the same wire names as the web client.
/// This enum remains as the voice API surface; matching, capture, formatting,
/// conflict detection and storage are shared with the general keybind layer.
enum VoiceKeybindAction {
  toggleMute('voice_toggle_mute'),
  toggleDeafen('voice_toggle_deafen'),
  pushToTalk('voice_push_to_talk'),
  pushToMute('voice_push_to_mute');

  const VoiceKeybindAction(this.wire);
  final String wire;

  AppKeybindAction get appAction => switch (this) {
    VoiceKeybindAction.toggleMute => AppKeybindAction.voiceToggleMute,
    VoiceKeybindAction.toggleDeafen => AppKeybindAction.voiceToggleDeafen,
    VoiceKeybindAction.pushToTalk => AppKeybindAction.voicePushToTalk,
    VoiceKeybindAction.pushToMute => AppKeybindAction.voicePushToMute,
  };

  bool get hold => appAction.hold;
  String get label => appAction.label;
  IconData get icon => appAction.icon;
}

bool get voiceKeybindsSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS);

List<String> defaultVoiceKeybindSequence(VoiceKeybindAction action) =>
    defaultKeybindSequence(action.appAction);

List<String> voiceKeybindSequence(
  SettingsStore settings,
  VoiceKeybindAction action,
) => keybindSequence(settings, action.appAction);

String? voiceModifierToken(LogicalKeyboardKey key) => keyModifierToken(key);
String canonicalVoiceKeyToken(LogicalKeyboardKey key) => canonicalKeyToken(key);
String physicalVoiceKeyCode(PhysicalKeyboardKey key) => physicalKeyCode(key);
String formatVoiceKeybind(List<String> sequence) =>
    formatKeybindSequence(sequence);
bool sameVoiceKeybind(List<String> a, List<String> b) =>
    sameKeybindSequence(a, b);

List<VoiceKeybindAction> voiceKeybindConflicts(
  SettingsStore settings,
  VoiceKeybindAction action,
) {
  const voiceActions = [
    VoiceKeybindAction.pushToTalk,
    VoiceKeybindAction.pushToMute,
    VoiceKeybindAction.toggleMute,
    VoiceKeybindAction.toggleDeafen,
  ];
  final conflicts = keybindConflicts(
    settings,
    action.appAction,
    actions: [for (final a in voiceActions) a.appAction],
  );
  return [
    for (final other in voiceActions)
      if (conflicts.contains(other.appAction)) other,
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

  bool _sequenceHasKey(List<String> sequence, LogicalKeyboardKey key) =>
      keybindSequenceHasKey(sequence, key);

  bool _allowedWhileTyping(List<String> sequence) =>
      keybindAllowedWhileTyping(sequence);

  bool _handleKey(KeyEvent event) {
    if (_recording || keybindRecording.value || !_inCall()) return false;
    if (event is KeyUpEvent) {
      final token = canonicalKeyToken(event.logicalKey);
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
      if (!matchesKeybindSequence(sequence, event)) return;
      if (!hold && keybindTypingContext() && !_allowedWhileTyping(sequence)) {
        return;
      }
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
      return !keybindTypingContext();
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
  final captured = await showKeybindCapture(
    context,
    allowModifierOnly: allowModifierOnly,
    onRecordingChanged: controller.setRecording,
  );
  if (captured == null) return null;
  return VoiceKeybindCapture(captured.sequence, captured.codes);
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
  Widget build(BuildContext context) => KeybindSettingTile(
    action: action.appAction,
    onRecordingChanged: controller.setRecording,
    actions: const [
      AppKeybindAction.voicePushToTalk,
      AppKeybindAction.voicePushToMute,
      AppKeybindAction.voiceToggleMute,
      AppKeybindAction.voiceToggleDeafen,
    ],
  );
}
