import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../router.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../voice/voice_manager.dart';
import '../../voice/voice_utils.dart';
import '../menus/context_menu.dart';
import '../menus/user_menu.dart';
import '../profile/profile.dart';
import '../widgets.dart';
import '../../core/i18n.dart';
import 'source_picker.dart';

enum BtnVariant { filled, tonal, standard, error }

class DoubleClickJoinListener extends StatefulWidget {
  const DoubleClickJoinListener({
    super.key,
    required this.tapKey,
    required this.onDoubleTap,
    required this.child,
  });
  final Object tapKey;
  final VoidCallback onDoubleTap;
  final Widget child;

  @override
  State<DoubleClickJoinListener> createState() =>
      _DoubleClickJoinListenerState();
}

class _DoubleClickJoinListenerState extends State<DoubleClickJoinListener> {
  static final Map<Object, DateTime> _lastTaps = {};

  void _pointerDown(PointerDownEvent _) {
    final now = DateTime.now();
    final last = _lastTaps[widget.tapKey];
    if (last != null && now.difference(last) < kDoubleTapTimeout) {
      _lastTaps.remove(widget.tapKey);
      widget.onDoubleTap();
    } else {
      _lastTaps[widget.tapKey] = now;
    }
  }

  @override
  Widget build(BuildContext context) =>
      Listener(onPointerDown: _pointerDown, child: widget.child);
}

/// Material 3 icon button used across the call UI (`IconButton` variants of the web client).
class VBtn extends StatelessWidget {
  const VBtn({
    super.key,
    required this.icon,
    required this.onPressed,
    this.variant = BtnVariant.standard,
    this.size = 40,
    this.tooltip,
  });
  final IconData icon;
  final VoidCallback? onPressed;
  final BtnVariant variant;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final (bg, fg) = switch (variant) {
      BtnVariant.filled => (cs.primary, cs.onPrimary),
      BtnVariant.tonal => (cs.secondaryContainer, cs.onSecondaryContainer),
      BtnVariant.error => (cs.error, cs.onError),
      BtnVariant.standard => (Colors.transparent, cs.onSurfaceVariant),
    };
    final disabled = onPressed == null;
    final b = Material(
      color: disabled ? cs.onSurface.withValues(alpha: .12) : bg,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(
            icon,
            size: size * .55,
            color: disabled ? cs.onSurface.withValues(alpha: .38) : fg,
          ),
        ),
      ),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

class VoiceStatefulIcons extends StatelessWidget {
  const VoiceStatefulIcons({
    super.key,
    required this.userId,
    this.muted = false,
    this.deafened = false,
    this.camera = false,
    this.screenshare = false,
  });
  final String userId;
  final bool muted, deafened, camera, screenshare;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final byUser = context.watch<SettingsStore>().userMuted(userId);
    final status = participantVoiceStatus(
      camera: camera,
      screenshare: screenshare,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        if (byUser)
          Tooltip(
            message: tr('You muted this user.'),
            child: Icon(Icons.mic_off, size: 16, color: cs.error),
          )
        else if (muted)
          const Icon(Icons.mic_off, size: 16),
        if (deafened) const Icon(Icons.headset_off, size: 16),
        if (status != VoiceStatus.voice)
          Icon(voiceStatusIcon(status), size: 16),
      ],
    );
  }
}

/// Participants shown below a channel in the sidebar (`VoiceChannelPreview`).
class VoiceChannelPreview extends StatelessWidget {
  const VoiceChannelPreview({
    super.key,
    required this.channelId,
    this.serverId,
  });
  final String channelId;
  final String? serverId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final voice = context.watch<VoiceManager>();
    final cs = context.cs;
    final live = voice.channelId == channelId && voice.room != null;
    final states = store.voiceStates[channelId]?.values.toList() ?? const [];
    if (!live && states.isEmpty) return const SizedBox.shrink();

    Widget row(
      String userId, {
      required bool speaking,
      required bool muted,
      required bool deafened,
      required bool camera,
      required bool screenshare,
    }) {
      final name = store.displayName(userId, server: serverId);
      return InkWell(
        borderRadius: br(Radii.md),
        onTap: () => showUserProfile(context, userId, serverId: serverId),
        child: Padding(
          padding: const EdgeInsets.all(Gap.sm),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: speaking ? cs.onSurface : cs.outline),
            child: Row(
              spacing: Gap.md,
              children: [
                Container(
                  decoration: speaking
                      ? BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: cs.primary, width: 2),
                        )
                      : null,
                  child: UserAvatar(userId: userId, size: 24),
                ),
                Expanded(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                VoiceStatefulIcons(
                  userId: userId,
                  muted: muted,
                  deafened: deafened,
                  camera: camera,
                  screenshare: screenshare,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(
        top: Gap.sm,
        bottom: Gap.sm,
        left: Gap.xl,
        right: Gap.md,
      ),
      child: Column(
        children: [
          if (live)
            for (final p in voice.participants)
              row(
                p.identity,
                speaking: voice.speaking.contains(p.identity),
                muted: p.isMuted,
                deafened: false,
                camera: p.isCameraEnabled(),
                screenshare: p.isScreenShareEnabled(),
              )
          else
            for (final s in states)
              row(
                s['id'] as String,
                speaking: false,
                muted: s['is_publishing'] == false,
                deafened: s['is_receiving'] == false,
                camera: s['camera'] == true,
                screenshare: s['screensharing'] == true,
              ),
        ],
      ),
    );
  }
}

// ---------------- Call card ----------------

class VoiceCallCardStatus extends StatelessWidget {
  const VoiceCallCardStatus({super.key, this.pip = false});
  final bool pip;

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final cs = context.cs;
    final connected = v.state == VoiceState.connected;
    final color = connected ? cs.primary : cs.outline;
    final (icon, text) = switch (v.state) {
      VoiceState.connected => (Icons.wifi_tethering, 'Connected'),
      VoiceState.connecting => (Icons.wifi_tethering, 'Connecting'),
      VoiceState.disconnected => (Icons.wifi_tethering_error, 'Disconnected'),
      VoiceState.reconnecting => (Icons.wifi_tethering, 'Reconnecting'),
      VoiceState.ready => (Icons.wifi_tethering, ''),
    };
    return TweenAnimationBuilder<double>(
      key: ValueKey(v.state),
      tween: Tween(begin: 1, end: connected ? 0 : 1),
      duration: context.watch<SettingsStore>().reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: const Interval(0, 1),
      builder: (c, t, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color),
          if (t > 0.05 || !connected)
            Padding(
              padding: const EdgeInsets.only(left: Gap.md),
              child: Opacity(
                opacity: connected ? t : 1,
                child: Text(text, style: TextStyle(color: color)),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> toggleScreenshareUi(
  BuildContext context,
  VoiceManager voice,
) async {
  final settings = context.read<SettingsStore>();
  if (voice.screenshare) {
    await showDialog<void>(
      context: context,
      builder: (_) => _ActiveShareControlDialog(voice: voice),
    );
    return;
  }
  String? sourceId;
  final desktop =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS);
  if (desktop) {
    final source = await SourcePickerDialog.show(context);
    if (source == null) return;
    sourceId = source.id;
  }
  var quality = settings.screenShareQuality;
  var audio = settings.screenShareAudio;
  if (settings.screenShareQualityAsk && context.mounted) {
    final res = await showDialog<(String, bool)>(
      context: context,
      builder: (c) => _ScreenShareSettingsDialog(
        quality: quality,
        audio: audio,
        videoResolution:
            context.read<ClientStore>().api.config?.videoResolution ?? [0, 0],
      ),
    );
    if (res == null) return;
    quality = res.$1;
    audio = res.$2;
  }
  // Clamp the chosen quality to what this account's limits allow.
  if (!context.mounted) return;
  final vr = context.read<ClientStore>().api.config?.videoResolution ?? [0, 0];
  bool allows(int w, int h) =>
      (vr[0] == 0 || vr[0] >= w) && (vr[1] == 0 || vr[1] >= h);
  if (quality == 'ultra' && !allows(3840, 2160)) {
    quality = allows(1920, 1080) ? 'high' : 'low';
  } else if (quality == 'high' && !allows(1920, 1080)) {
    quality = 'low';
  }
  await voice.startScreenshare(
    sourceId: sourceId,
    quality: quality,
    audio: audio,
  );
}

class _ScreenShareSettingsDialog extends StatefulWidget {
  const _ScreenShareSettingsDialog({
    required this.quality,
    required this.audio,
    required this.videoResolution,
  });
  final String quality;
  final bool audio;
  final List<int> videoResolution;
  @override
  State<_ScreenShareSettingsDialog> createState() =>
      _ScreenShareSettingsDialogState();
}

class _ScreenShareSettingsDialogState
    extends State<_ScreenShareSettingsDialog> {
  late String q = widget.quality;
  late bool a = widget.audio;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Screen Share Settings')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RadioGroup<String>(
          groupValue: q,
          onChanged: (v) => setState(() => q = v ?? q),
          child: Column(
            children: [
              const RadioListTile<String>(
                value: 'low',
                title: Text('720p at 30fps'),
              ),
              if ((widget.videoResolution[0] == 0 ||
                      widget.videoResolution[0] >= 1920) &&
                  (widget.videoResolution[1] == 0 ||
                      widget.videoResolution[1] >= 1080)) ...[
                const RadioListTile<String>(
                  value: 'high',
                  title: Text('1080p at 30fps'),
                ),
                const RadioListTile<String>(
                  value: 'text',
                  title: Text('Source resolution at 5fps (text)'),
                ),
              ],
              if ((widget.videoResolution[0] == 0 ||
                      widget.videoResolution[0] >= 3840) &&
                  (widget.videoResolution[1] == 0 ||
                      widget.videoResolution[1] >= 2160))
                const RadioListTile<String>(
                  value: 'ultra',
                  title: Text('4K at 30fps'),
                ),
            ],
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: a,
          onChanged: (v) => setState(() => a = v ?? a),
          title: Text(tr('Share audio')),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (q, a)),
        child: const Text('Share'),
      ),
    ],
  );
}

/// Controls for an in-progress screenshare: toggling share audio applies
/// instantly, while changing the capture quality or source stages a brief
/// share restart until Apply is pressed.
class _ActiveShareControlDialog extends StatefulWidget {
  const _ActiveShareControlDialog({required this.voice});
  final VoiceManager voice;

  @override
  State<_ActiveShareControlDialog> createState() =>
      _ActiveShareControlDialogState();
}

class _ActiveShareControlDialogState extends State<_ActiveShareControlDialog> {
  late String quality = widget.voice.screenshareParams.$2;
  String? newSourceId;
  String? newSourceName;
  bool applying = false;

  bool get restartNeeded =>
      newSourceId != null || quality != widget.voice.screenshareParams.$2;

  Future<void> pickSource() async {
    final source = await SourcePickerDialog.show(context);
    if (source != null && mounted) {
      setState(() {
        newSourceId = source.id;
        newSourceName = source.name;
      });
    }
  }

  Future<void> apply() async {
    if (applying) return;
    setState(() => applying = true);
    await widget.voice.changeScreenshare(
      newSourceId: newSourceId,
      quality: quality,
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final desktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS);
    final vr =
        context.read<ClientStore>().api.config?.videoResolution ?? [0, 0];
    return ListenableBuilder(
      listenable: widget.voice,
      builder: (context, _) {
        final sharing = widget.voice.screenshare;
        return AlertDialog(
          title: Text(tr('Screen Share')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!sharing)
                Padding(
                  padding: const EdgeInsets.only(bottom: Gap.sm),
                  child: Text(tr('Screen sharing has ended.')),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: widget.voice.screenShareAudioActive,
                onChanged: sharing
                    ? (_) => widget.voice.toggleScreenShareAudio()
                    : null,
                title: Text(tr('Share audio')),
              ),
              const SizedBox(height: Gap.xs),
              Text(
                tr('Quality — applies after a brief restart'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              RadioGroup<String>(
                groupValue: quality,
                onChanged: (v) {
                  if (sharing) setState(() => quality = v ?? quality);
                },
                child: Column(
                  children: [
                    const RadioListTile<String>(
                      value: 'low',
                      title: Text('720p at 30fps'),
                    ),
                    if ((vr[0] == 0 || vr[0] >= 1920) &&
                        (vr[1] == 0 || vr[1] >= 1080)) ...[
                      const RadioListTile<String>(
                        value: 'high',
                        title: Text('1080p at 30fps'),
                      ),
                      const RadioListTile<String>(
                        value: 'text',
                        title: Text('Source resolution at 5fps (text)'),
                      ),
                    ],
                    if ((vr[0] == 0 || vr[0] >= 3840) &&
                        (vr[1] == 0 || vr[1] >= 2160))
                      const RadioListTile<String>(
                        value: 'ultra',
                        title: Text('4K at 30fps'),
                      ),
                  ],
                ),
              ),
              if (desktop) ...[
                const SizedBox(height: Gap.xs),
                OutlinedButton.icon(
                  onPressed: sharing ? pickSource : null,
                  icon: const Icon(Icons.switch_access_shortcut, size: 18),
                  label: Text(
                    newSourceName == null
                        ? tr('Change window or screen')
                        : '${tr('New source')}: $newSourceName',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: sharing
                  ? () {
                      widget.voice.stopScreenshare();
                      Navigator.pop(context);
                    }
                  : null,
              icon: const Icon(Icons.stop_screen_share, size: 18),
              label: Text(tr('Stop sharing')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Close')),
            ),
            FilledButton(
              onPressed: sharing && restartNeeded && !applying ? apply : null,
              child: Text(tr('Apply')),
            ),
          ],
        );
      },
    );
  }
}

class VoiceActions extends StatelessWidget {
  const VoiceActions({super.key, this.xs = false});
  final bool xs;

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final size = xs ? 32.0 : 40.0;
    final video = store.api.config?.video ?? true;
    final speak = v.speakingPermission;
    final listen = v.listenPermission;
    final phone = MediaQuery.sizeOf(context).width <= 640;

    final buttons = <Widget>[
      if (xs)
        VBtn(
          size: size,
          icon: Icons.north_west,
          tooltip: tr('Return to voice channel'),
          onPressed: () {
            final c = store.channels[v.channelId];
            final sid = c?['server'];
            context.goPath(
              sid == null
                  ? '/channel/${v.channelId}'
                  : '/server/$sid/channel/${v.channelId}',
            );
          },
        ),
      if (!xs && v.layout == VoiceLayout.collapsed)
        VBtn(
          size: size,
          icon: Icons.unfold_more,
          tooltip: tr('Restore call window'),
          onPressed: () => v.toggleLayout(VoiceLayout.collapsed),
        ),
      VBtn(
        size: size,
        variant: v.microphone ? BtnVariant.filled : BtnVariant.tonal,
        icon: v.microphone ? Icons.mic : Icons.mic_off,
        tooltip: speak
            ? (v.microphone ? 'Mute' : 'Unmute')
            : 'Missing permission',
        onPressed: speak ? v.toggleMute : null,
      ),
      VBtn(
        size: size,
        variant: v.deafened || !listen ? BtnVariant.tonal : BtnVariant.filled,
        icon: v.deafened || !listen ? Icons.headset_off : Icons.headset,
        tooltip: listen
            ? (v.deafened ? 'Undeafen' : 'Deafen')
            : 'Missing permission',
        onPressed: listen ? v.toggleDeafen : null,
      ),
      VBtn(
        size: size,
        variant: video && v.video ? BtnVariant.filled : BtnVariant.tonal,
        icon: Icons.videocam,
        tooltip: video
            ? (v.video ? 'Stop camera' : 'Start camera')
            : 'Coming soon! 👀',
        onPressed: video ? v.toggleCamera : null,
      ),
      if (video &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS) &&
          !kIsWeb)
        VBtn(
          size: size,
          icon: Icons.flip_camera_android,
          tooltip: 'Switch camera',
          onPressed: v.switchCamera,
        ),
      VBtn(
        size: size,
        variant: video && v.screenshare ? BtnVariant.filled : BtnVariant.tonal,
        icon: v.screenshare ? Icons.stop_screen_share : Icons.screen_share,
        tooltip: video
            ? (v.screenshare ? 'Screen share options' : 'Share screen')
            : 'Coming soon! 👀',
        onPressed: video && (v.screenShareSupported || v.screenshare)
            ? () => toggleScreenshareUi(context, v)
            : null,
      ),
      VBtn(
        size: size,
        variant: BtnVariant.error,
        icon: Icons.call_end,
        tooltip: tr('End call'),
        onPressed: v.disconnect,
      ),
    ];

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: phone ? Gap.sm : Gap.md,
      children: buttons,
    );
    return Container(
      padding: EdgeInsets.all(phone ? Gap.xs : Gap.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: phone
          ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: row)
          : row,
    );
  }
}

class _LayoutButtons extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final desktop =
        screenClassOf(MediaQuery.sizeOf(context)) == ScreenClass.desktop;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (desktop)
          VBtn(
            icon: Icons.unfold_less,
            tooltip: tr('Collapse call window'),
            onPressed: () => v.toggleLayout(VoiceLayout.collapsed),
          ),
        VBtn(
          icon: v.layout == VoiceLayout.fullscreen
              ? Icons.fullscreen_exit
              : Icons.fullscreen,
          onPressed: () => v.toggleLayout(VoiceLayout.fullscreen),
        ),
      ],
    );
  }
}

/// Preview card shown while not in a call (`VoiceCallCardPreview`).
class VoiceCallPreviewCard extends StatelessWidget {
  const VoiceCallPreviewCard({super.key, required this.channel});
  final Map<String, dynamic> channel;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final voice = context.watch<VoiceManager>();
    final cs = context.cs;
    final id = channel['_id'] as String;
    final ids = (store.voiceStates[id]?.keys ?? const <String>[]).toList();
    final names = [
      for (final u in ids)
        store.isDeletedUser(store.user(u))
            ? 'Deleted User'
            : store.user(u)?['username'] as String?,
    ].whereType<String>().toList();
    final sub = names.length > 3
        ? 'with ${names.length} others'
        : names.isNotEmpty
        ? 'with ${names.join(', ')}'
        : 'Start the call';
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        height: 120,
        margin: const EdgeInsets.all(Gap.md),
        decoration: BoxDecoration(
          color: cs.secondaryContainer,
          borderRadius: br(Radii.lg),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: br(Radii.lg),
          child: InkWell(
            borderRadius: br(Radii.lg),
            onTap: store.can(id, Perm.connect) ? () => voice.connect(id) : null,
            child: Padding(
              padding: const EdgeInsets.all(Gap.lg),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: cs.onSecondaryContainer),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Gap.sm,
                  children: [
                    SizedBox(
                      height: 24,
                      child: ids.isEmpty
                          ? const Icon(Icons.voice_chat, size: 24)
                          : Stack(
                              children: [
                                for (var i = 0; i < ids.length; i++)
                                  Positioned(
                                    left: i * 15.0,
                                    child: UserAvatar(userId: ids[i], size: 24),
                                  ),
                              ],
                            ),
                    ),
                    Text(
                      voice.state == VoiceState.ready
                          ? 'Join the voice channel'
                          : 'Switch to this voice channel',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- Participant tile ----------------

class ParticipantTileWidget extends StatefulWidget {
  const ParticipantTileWidget({
    super.key,
    required this.tile,
    this.compact = false,
  });
  final VoiceTile tile;
  final bool compact;

  @override
  State<ParticipantTileWidget> createState() => _ParticipantTileWidgetState();
}

class _ParticipantTileWidgetState extends State<ParticipantTileWidget> {
  final TransformationController _zoomController = TransformationController();

  @override
  void initState() {
    super.initState();
    final pub = widget.tile.publication;
    // Camera video subscribes on visibility; screenshares stay unsubscribed
    // until the user opts in via Watch Stream to save bandwidth.
    if (!widget.tile.isScreenshare &&
        pub is lk.RemoteTrackPublication &&
        !pub.subscribed) {
      pub.subscribe();
    }
  }

  @override
  void dispose() {
    _zoomController.dispose();
    super.dispose();
  }

  double get _currentScale => _zoomController.value.getMaxScaleOnAxis();

  void _resetZoom() {
    _zoomController.value = Matrix4.identity();
  }

  void _zoomBy(double factor, {Offset? focalPoint, Size? viewportSize}) {
    final currentScale = _currentScale;
    final targetScale = (currentScale * factor).clamp(1.0, 5.0);
    if ((targetScale - currentScale).abs() < 1e-4) return;
    if (targetScale <= 1.001) {
      _resetZoom();
      return;
    }
    final actualFactor = targetScale / currentScale;
    final size = viewportSize ?? context.size ?? const Size(400, 225);
    final fp = focalPoint ?? Offset(size.width / 2, size.height / 2);

    final m = _zoomController.value.clone();
    // Scale around the viewport focal point: T(fp) * S(actualFactor) * T(-fp) * m
    final next = Matrix4.identity()
      ..translateByDouble(fp.dx, fp.dy, 0.0, 1.0)
      ..scaleByDouble(actualFactor, actualFactor, 1.0, 1.0)
      ..translateByDouble(-fp.dx, -fp.dy, 0.0, 1.0)
      ..multiply(m);

    // Clamp translation so content remains within [-(scale-1)*size, 0]
    final storage = next.storage;
    final minTx = -(targetScale - 1.0) * size.width;
    final minTy = -(targetScale - 1.0) * size.height;
    storage[12] = storage[12].clamp(minTx, 0.0);
    storage[13] = storage[13].clamp(minTy, 0.0);
    _zoomController.value = next;
  }

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final cs = context.cs;
    final t = widget.tile;
    final p = t.participant;
    final isScreen = t.isScreenshare;
    final focused = v.isFocus(t);
    final hasVideo = t.hasVideo;
    final speaking = !isScreen && v.speaking.contains(p.identity);
    final name = store.displayName(p.identity);
    final screenAudioMuted = isScreen && settings.screenShareMuted(p.identity);
    final canZoom =
        hasVideo &&
        (focused || v.layout == VoiceLayout.fullscreen) &&
        !widget.compact;

    if (!focused &&
        v.layout != VoiceLayout.fullscreen &&
        _currentScale > 1.001) {
      _zoomController.value = Matrix4.identity();
    }

    if (isScreen && (t.publication?.muted ?? true)) {
      return const SizedBox.shrink();
    }

    // Remote shares are opt-in: until the user chooses to watch, the tile
    // shows a prompt instead of the (unsubscribed) video.
    final remoteShare = isScreen && p is lk.RemoteParticipant;
    final watching = remoteShare && v.isWatching(p.sid);
    final watchPrompt = remoteShare && !watching;

    Widget? videoChild;
    if (hasVideo && !watchPrompt) {
      final renderer = lk.VideoTrackRenderer(
        t.publication!.track as lk.VideoTrack,
        fit: lk.VideoViewFit.contain,
      );
      if (canZoom) {
        videoChild = Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
              final factor = event.scrollDelta.dy < 0 ? 1.15 : (1 / 1.15);
              _zoomBy(factor, focalPoint: event.localPosition);
            }
          },
          child: InteractiveViewer(
            transformationController: _zoomController,
            minScale: 1.0,
            maxScale: 5.0,
            panEnabled: true,
            scaleEnabled: true,
            child: renderer,
          ),
        );
      } else {
        videoChild = renderer;
      }
    }

    return GestureDetector(
      onTap: () {
        if (watchPrompt) return;
        if (!hasVideo && !isScreen) return;
        v.toggleFocus(t);
      },
      onLongPressStart: (d) => showUserVoiceMenu(
        context,
        p.identity,
        d.globalPosition,
        screenshare: isScreen,
      ),
      onSecondaryTapUp: (d) => showUserVoiceMenu(
        context,
        p.identity,
        d.globalPosition,
        screenshare: isScreen,
      ),
      child: AnimatedContainer(
        duration: settings.reduceMotion(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          color: const Color(0x22000000),
          borderRadius: br(Radii.lg),
          border: Border.all(
            color: speaking ? cs.primary : Colors.transparent,
            width: 3,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (videoChild != null)
              videoChild
            else if (watchPrompt)
              Center(
                child: widget.compact
                    ? IconButton.filled(
                        iconSize: 20,
                        tooltip: tr('Watch Stream'),
                        onPressed: () => v.watchStream(p),
                        icon: const Icon(Icons.play_arrow),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: Gap.md,
                        children: [
                          UserAvatar(userId: p.identity, size: 48),
                          FilledButton.icon(
                            onPressed: () => v.watchStream(p),
                            icon: const Icon(Icons.play_arrow, size: 18),
                            label: Text(tr('Watch Stream')),
                          ),
                        ],
                      ),
              )
            else
              Center(
                child: UserAvatar(
                  userId: p.identity,
                  size: widget.compact ? 32 : 48,
                ),
              ),
            if (watching && !widget.compact)
              Positioned(
                top: Gap.sm,
                right: Gap.sm,
                child: VBtn(
                  size: 28,
                  icon: Icons.close,
                  tooltip: tr('Stop watching'),
                  onPressed: () => v.stopWatching(p),
                ),
              ),
            Positioned(
              left: Gap.lg,
              right: Gap.lg,
              bottom: Gap.md,
              child: Opacity(
                opacity: 1,
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    color: cs.onSurface,
                    shadows: hasVideo ? const [Shadow(blurRadius: 4)] : null,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isScreen)
                        (screenAudioMuted ||
                                (t.participant.audioTrackPublications
                                    .where(
                                      (x) =>
                                          x.source ==
                                          lk.TrackSource.screenShareAudio,
                                    )
                                    .isEmpty))
                            ? Icon(
                                Icons.volume_off,
                                size: 18,
                                color: screenAudioMuted ? cs.error : null,
                              )
                            : const SizedBox.shrink()
                      else
                        VoiceStatefulIcons(
                          userId: p.identity,
                          muted: p.isMuted,
                          camera: p.isCameraEnabled(),
                          screenshare: p.isScreenShareEnabled(),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (isScreen &&
                (focused || v.layout == VoiceLayout.fullscreen) &&
                !widget.compact)
              Positioned(
                top: Gap.sm,
                left: Gap.sm,
                child: ValueListenableBuilder<Matrix4>(
                  valueListenable: _zoomController,
                  builder: (context, matrix, _) {
                    final scale = matrix.getMaxScaleOnAxis();
                    final zoomed = scale > 1.01;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(
                          alpha: 0.75,
                        ),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 2,
                        children: [
                          VBtn(
                            size: 28,
                            icon: Icons.zoom_out,
                            tooltip: tr('Zoom out'),
                            onPressed: scale > 1.01
                                ? () => _zoomBy(1 / 1.25)
                                : null,
                          ),
                          VBtn(
                            size: 28,
                            icon: Icons.zoom_in,
                            tooltip: tr('Zoom in'),
                            onPressed: scale < 4.99
                                ? () => _zoomBy(1.25)
                                : null,
                          ),
                          if (zoomed)
                            VBtn(
                              size: 28,
                              icon: Icons.restart_alt,
                              tooltip:
                                  '${(scale * 100).round()}% (${tr('Reset zoom')})',
                              onPressed: _resetZoom,
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            if (focused)
              Positioned(
                top: 4,
                right: 4,
                child: Icon(
                  Icons.push_pin,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> showUserVoiceMenu(
  BuildContext context,
  String userId,
  Offset position, {
  bool screenshare = false,
}) {
  final store = context.read<ClientStore>();
  final channelId = context.read<VoiceManager>().channelId;
  final channel = channelId == null ? null : store.channels[channelId];
  return showContextMenu(
    context,
    position,
    userMenu(
      context,
      userId,
      channel: channel,
      inVoice: true,
      isScreenshare: screenshare,
    ),
  );
}

// ---------------- Active room ----------------

class VoiceActiveRoom extends StatelessWidget {
  const VoiceActiveRoom({super.key});

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final collapsed = v.layout == VoiceLayout.collapsed;
    final fullscreen = v.layout == VoiceLayout.fullscreen;
    final phone = MediaQuery.sizeOf(context).width <= 640;

    return Padding(
      padding: collapsed
          ? EdgeInsets.zero
          : fullscreen
          ? const EdgeInsets.all(Gap.sm)
          : const EdgeInsets.all(Gap.md),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: Gap.md,
        children: [
          if (!collapsed) const Expanded(child: _Participants()),
          if (phone)
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Opacity(
                        opacity: collapsed ? 0 : 1,
                        child: const VoiceCallCardStatus(),
                      ),
                    ),
                    Opacity(
                      opacity: collapsed ? 0 : 1,
                      child: _LayoutButtons(),
                    ),
                  ],
                ),
                const VoiceActions(),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.md),
                      child: Opacity(
                        opacity: collapsed ? 0 : 1,
                        child: const VoiceCallCardStatus(),
                      ),
                    ),
                  ),
                ),
                const VoiceActions(),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.md),
                      child: _LayoutButtons(),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Participants extends StatelessWidget {
  const _Participants();

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final tiles = v.tiles;
    final focus = v.focusTile;
    final fullscreen = v.layout == VoiceLayout.fullscreen;

    return LayoutBuilder(
      builder: (context, box) {
        if (focus != null) {
          final others = tiles.where((t) => t.id != focus.id).toList();
          final stripH = box.maxHeight.isFinite
              ? (box.maxHeight * .18).clamp(96.0, 180.0)
              : 120.0;
          return Stack(
            children: [
              Column(
                spacing: Gap.sm,
                children: [
                  Expanded(
                    child: ParticipantTileWidget(
                      key: ValueKey(focus.id),
                      tile: focus,
                    ),
                  ),
                  if (v.showBar)
                    SizedBox(
                      height: stripH,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final t in others)
                            Padding(
                              padding: const EdgeInsets.only(right: Gap.sm),
                              child: AspectRatio(
                                aspectRatio: 16 / 9,
                                child: ParticipantTileWidget(
                                  key: ValueKey(t.id),
                                  tile: t,
                                  compact: true,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
              Positioned(
                top: Gap.xs,
                left: 0,
                right: 0,
                child: Center(
                  child: VBtn(
                    size: 32,
                    variant: BtnVariant.tonal,
                    icon: v.showBar
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_up,
                    tooltip: v.showBar ? 'Hide Others' : 'Show Others',
                    onPressed: v.toggleShowBar,
                  ),
                ),
              ),
            ],
          );
        }

        final w = box.maxWidth;
        final h = box.maxHeight;
        final phone = MediaQuery.sizeOf(context).width <= 640;
        final tileW = computeVoiceTileWidth(
          maxWidth: w,
          maxHeight: h,
          count: tiles.length,
          phone: phone,
          fullscreen: fullscreen,
        );
        return Center(
          child: SingleChildScrollView(
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: Gap.md,
              runSpacing: Gap.md,
              children: [
                for (final t in tiles)
                  SizedBox(
                    width: tileW,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ParticipantTileWidget(
                        key: ValueKey(t.id),
                        tile: t,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Computes the 16:9 tile width for [count] participant cards inside a
/// container of size ([maxWidth], [maxHeight]) so cards resize cleanly without
/// overflowing the voice modal.
double computeVoiceTileWidth({
  required double maxWidth,
  required double maxHeight,
  required int count,
  required bool phone,
  required bool fullscreen,
  double spacing = Gap.md,
}) {
  if (maxWidth <= 0) return 0;
  final n = max(1, count);
  if (maxHeight.isFinite && maxHeight > 0) {
    var bestW = 0.0;
    for (var cols = 1; cols <= n; cols++) {
      final rows = (n / cols).ceil();
      final availW = (maxWidth - spacing * (cols - 1)) / cols;
      final availH = (maxHeight - spacing * (rows - 1)) / rows;
      if (availW <= 0 || availH <= 0) continue;
      final fitW = min(availW, availH * 16 / 9);
      if (fitW > bestW) bestW = fitW;
    }
    final minScrollW = min(maxWidth, phone ? 120.0 : 160.0);
    if (bestW >= minScrollW) return min(bestW, maxWidth);
    // Keep tiles wide enough to display participant names and status icons;
    // VoiceActiveRoom wraps the tile grid in a SingleChildScrollView so short
    // windows scroll instead of crushing cards below readable width.
    return minScrollW;
  }
  final minW = phone ? min(maxWidth * .42, 180.0) : 250.0;
  var tileW = max(minW, maxWidth / n - spacing);
  if (fullscreen) {
    tileW = min(maxWidth, max(minW, maxWidth / min(n, 3) - Gap.lg));
  }
  return min(tileW, maxWidth);
}

/// Call card placed at the top of a channel page, mirroring `VoiceChannelCallCardMount`.
class VoiceCallCardSlot extends StatelessWidget {
  const VoiceCallCardSlot({super.key, required this.channel});
  final Map<String, dynamic> channel;

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final cs = context.cs;
    final id = channel['_id'] as String;
    if (!v.showCard(channel)) return const SizedBox.shrink();

    if (!(v.inCall && v.channelId == id)) {
      return VoiceCallPreviewCard(channel: channel);
    }
    if (v.layout == VoiceLayout.fullscreen) {
      return const SizedBox.shrink();
    }
    final height = v.layout == VoiceLayout.collapsed
        ? 56.0
        : MediaQuery.sizeOf(context).height * .4;
    return Padding(
      padding: const EdgeInsets.all(Gap.md),
      child: SizedBox(
        height: height,
        child: ClipRRect(
          borderRadius: br(Radii.lg),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: v.layout == VoiceLayout.collapsed
                  ? Colors.transparent
                  : cs.secondaryContainer,
              borderRadius: br(Radii.lg),
            ),
            child: const VoiceActiveRoom(),
          ),
        ),
      ),
    );
  }
}

// ---------------- PiP + fullscreen overlay ----------------

class VoiceOverlay extends StatefulWidget {
  const VoiceOverlay({
    super.key,
    required this.currentChannelId,
    required this.child,
  });
  final String? currentChannelId;
  final Widget child;

  @override
  State<VoiceOverlay> createState() => _VoiceOverlayState();
}

class _VoiceOverlayState extends State<VoiceOverlay> {
  Alignment _corner = Alignment.topRight;
  Offset? _drag;

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final cs = context.cs;
    final size = MediaQuery.sizeOf(context);
    final showPip =
        v.inCall &&
        v.layout != VoiceLayout.fullscreen &&
        widget.currentChannelId != v.channelId;
    final w = min(300.0, size.width - 24);
    const h = 170.0;

    // The fullscreen room covers every route, so a channel switch would
    // otherwise happen invisibly behind it. Drop back to the PiP instead.
    if (v.inCall &&
        v.layout == VoiceLayout.fullscreen &&
        widget.currentChannelId != v.channelId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) v.resetLayout();
      });
    }

    return Stack(
      children: [
        widget.child,
        if (v.inCall && v.layout == VoiceLayout.fullscreen)
          Positioned.fill(
            child: Material(
              color: cs.secondaryContainer,
              child: const SafeArea(child: VoiceActiveRoom()),
            ),
          ),
        if (showPip)
          AnimatedAlign(
            duration: _drag == null
                ? const Duration(milliseconds: 200)
                : Duration.zero,
            curve: Curves.easeOutBack,
            alignment: _corner,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 72, 16, 72),
              child: GestureDetector(
                onPanUpdate: (d) => setState(() {
                  _drag = (_drag ?? Offset.zero) + d.delta;
                  final x = (_corner.x + d.delta.dx / (size.width / 2)).clamp(
                    -1.0,
                    1.0,
                  );
                  final y = (_corner.y + d.delta.dy / (size.height / 2)).clamp(
                    -1.0,
                    1.0,
                  );
                  _corner = Alignment(x, y);
                }),
                onPanEnd: (_) => setState(() {
                  _corner = Alignment(
                    _corner.x < 0 ? -1 : 1,
                    _corner.y < 0 ? -1 : 1,
                  );
                  _drag = null;
                }),
                child: SizedBox(width: w, height: h, child: const _PipCard()),
              ),
            ),
          ),
      ],
    );
  }
}

class _PipCard extends StatelessWidget {
  const _PipCard();

  void _expand(BuildContext context, VoiceManager voice) {
    final store = context.read<ClientStore>();
    final channelId = voice.channelId;
    if (channelId == null) return;
    final serverId = store.channels[channelId]?['server'] as String?;
    voice.resetLayout();
    context.goPath(
      serverId == null
          ? '/channel/$channelId'
          : '/server/$serverId/channel/$channelId',
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = context.watch<VoiceManager>();
    final cs = context.cs;
    final focus = v.focusTile;
    final store = context.watch<ClientStore>();
    return Material(
      color: cs.secondaryContainer,
      borderRadius: br(Radii.lg),
      elevation: 6,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (focus != null && focus.hasVideo)
            lk.VideoTrackRenderer(
              focus.publication!.track as lk.VideoTrack,
              fit: lk.VideoViewFit.cover,
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 56, top: 28),
              child: Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final p in v.participants)
                      Container(
                        decoration: v.speaking.contains(p.identity)
                            ? BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: cs.primary, width: 2),
                              )
                            : null,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            UserAvatar(userId: p.identity, size: 24),
                            if (p.isMuted)
                              const Icon(
                                Icons.mic_off,
                                size: 14,
                                color: Colors.white70,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          // Tapping the non-interactive part of the floating card re-enters
          // and expands the call, matching the floating-call PiP behaviour of
          // the other clients. This layer intentionally sits below the status
          // and action controls so those buttons keep their normal gestures.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _expand(context, v),
            ),
          ),
          const Positioned(
            left: Gap.md,
            top: Gap.md,
            child: VoiceCallCardStatus(pip: true),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: Gap.md,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: FittedBox(child: VoiceActions(xs: true)),
              ),
            ),
          ),
          if (store.channels[v.channelId] == null) const SizedBox.shrink(),
        ],
      ),
    );
  }
}
