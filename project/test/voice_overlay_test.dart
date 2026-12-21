import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:dawnchat/src/api/client_store.dart';
import 'package:dawnchat/src/state/settings_store.dart';
import 'package:dawnchat/src/theme/app_theme.dart';
import 'package:dawnchat/src/ui/voice/voice_ui.dart';
import 'package:dawnchat/src/voice/voice_manager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The fullscreen voice room covers every route, so a channel switch used to
/// happen invisibly behind it. The overlay must drop fullscreen back to the
/// PiP layout whenever the visible channel is not the call channel.
void main() {
  testWidgets('fullscreen call shrinks when switching channels', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    GoogleFonts.config.allowRuntimeFetching = false;
    final settings = await SettingsStore.load();
    final store = ClientStore(settings);
    final sounds = SoundService(settings);
    final voice = VoiceManager(store, settings, sounds)
      ..channelId = 'chan-a'
      ..state = VoiceState.connected
      ..layout = VoiceLayout.fullscreen;

    Widget app(String? currentChannel) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: store),
          Provider.value(value: sounds),
          ChangeNotifierProvider.value(value: voice),
        ],
        child: MaterialApp(
          theme: buildTheme(settings, Brightness.dark),
          home: VoiceOverlay(
            currentChannelId: currentChannel,
            child: const Scaffold(body: Text('channel body')),
          ),
        ),
      );
    }

    // Viewing the call channel itself: fullscreen stays up.
    await tester.pumpWidget(app('chan-a'));
    await tester.pump();
    expect(voice.layout, VoiceLayout.fullscreen);

    // Switching to another channel: the post-frame shrink resets the layout
    // so the PiP appears instead of the invisible-behind-fullscreen room.
    await tester.pumpWidget(app('chan-b'));
    await tester.pump();
    await tester.pump();
    expect(voice.layout, isNull);

    // Navigating to a channel-less page also shrinks.
    voice.layout = VoiceLayout.fullscreen;
    await tester.pumpWidget(app(null));
    await tester.pump();
    await tester.pump();
    expect(voice.layout, isNull);

    // Never in fullscreen: nothing to reset, no crash on the same check.
    voice.layout = VoiceLayout.expanded;
    await tester.pumpWidget(app('chan-a'));
    await tester.pump();
    await tester.pump();
    expect(voice.layout, VoiceLayout.expanded);

    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });
}
