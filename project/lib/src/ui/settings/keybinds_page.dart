import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../keybinds/keybinds.dart';
import '../../state/settings_store.dart';
import '../../voice/voice_keybinds.dart';
import '../../voice/voice_manager.dart';
import '../widgets.dart';
import '../../core/i18n.dart';

/// Native port of the web client's user keybind settings. Escape actions that
/// depend on transient UI context stay fixed upstream as well; the rows here
/// are exactly the actions upstream exposes for customization.
class KeybindsPage extends StatelessWidget {
  const KeybindsPage({super.key, required this.onNavigate});
  final void Function(String page) onNavigate;

  VoiceKeybindController? _voiceController(BuildContext context) {
    try {
      return context.read<VoiceManager>().keybinds;
    } on ProviderNotFoundException {
      return null;
    }
  }

  Widget _tile(
    BuildContext context,
    AppKeybindAction action, {
    bool voice = false,
  }) {
    return KeybindSettingTile(
      action: action,
      onRecordingChanged: voice
          ? _voiceController(context)?.setRecording
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    final pushToTalk = settings.inputMode == 'push_to_talk';
    final voiceActions = [
      if (pushToTalk)
        AppKeybindAction.voicePushToTalk
      else
        AppKeybindAction.voicePushToMute,
      AppKeybindAction.voiceToggleMute,
      AppKeybindAction.voiceToggleDeafen,
    ];

    // The settings scaffold already scrolls; returning a ListView here
    // crashes layout with an unbounded-height viewport and the page renders
    // empty everywhere (upstream issue #37).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr('Voice')),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: const Icon(Icons.settings_voice),
              title: Text(tr('Input mode')),
              description: Text(
                tr(pushToTalk ? 'Push to Talk' : 'Voice Activity'),
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () => onNavigate('voice'),
            ),
            for (final action in voiceActions)
              _tile(context, action, voice: true),
          ],
        ),
        SectionTitle(tr('Navigation')),
        CategoryGroup(
          children: [
            for (final action in const [
              AppKeybindAction.quickSwitch,
              AppKeybindAction.navigationChannelUp,
              AppKeybindAction.navigationChannelDown,
              AppKeybindAction.navigationServerUp,
              AppKeybindAction.navigationServerDown,
            ])
              _tile(context, action),
          ],
        ),
        SectionTitle(tr('Chat')),
        CategoryGroup(
          children: [
            for (final action in const [
              AppKeybindAction.chatJumpEnd,
              AppKeybindAction.chatMarkServerAsRead,
            ])
              _tile(context, action),
          ],
        ),
      ],
    );
  }
}
