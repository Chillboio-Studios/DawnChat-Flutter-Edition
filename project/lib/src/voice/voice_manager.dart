import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../api/client_store.dart';
import '../api/permissions.dart';
import '../api/transport.dart';
import '../call/call_service.dart';
import '../core/media_kit_init.dart';
import '../state/settings_store.dart';
import 'voice_keybinds.dart';

/// Plays the client sounds from assets/sounds.
class SoundService {
  SoundService(this.settings);
  final SettingsStore settings;
  mk.Player? _playerInstance;
  mk.Player get _player => _playerInstance ??= () {
    ensureMediaKitInitialized();
    return mk.Player();
  }();

  static const _files = {
    'deafen': 'deafen.ogg',
    'message': 'message_sound.ogg',
    'mute': 'mute.ogg',
    'ringtoneIncoming': 'ringtone_incoming.ogg',
    'ringtoneOutgoing': 'ringtone_outgoing.ogg',
    'streamEnd': 'stream_end.ogg',
    'streamStart': 'stream_start.ogg',
    'streamViewerJoin': 'stream_viewer_join.ogg',
    'streamViewerLeave': 'stream_viewer_leave.ogg',
    'undeafen': 'undeafen.ogg',
    'unmute': 'unmute.ogg',
    'userJoinVoice': 'user_join_voice.ogg',
    'userLeaveVoice': 'user_leave_voice.ogg',
    'userMoved': 'user_moved.ogg',
  };

  Future<void> play(String key, {bool force = false, bool loop = false}) async {
    if (!force && !settings.soundEnabled(key)) return;
    final file = _files[key];
    if (file == null) return;
    try {
      await _player.stop();
      await _player.setPlaylistMode(
        loop ? mk.PlaylistMode.single : mk.PlaylistMode.none,
      );
      await _player.open(mk.Media('asset:///assets/sounds/$file'));
    } catch (_) {}
  }

  /// Stops any currently playing sound (e.g. a ringing tone).
  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }
}

enum VoiceState { ready, connecting, connected, disconnected, reconnecting }

enum VoiceLayout { collapsed, expanded, fullscreen }

/// A camera or screenshare tile in the call.
class VoiceTile {
  VoiceTile(this.participant, this.source, this.publication);
  final Participant participant;
  final TrackSource source;
  final TrackPublication? publication;
  bool get isScreenshare => source == TrackSource.screenShareVideo;
  String get id => '${source.name}_${participant.sid}';
  bool get hasVideo =>
      publication != null &&
      !publication!.muted &&
      publication!.track is VideoTrack;
}

/// LiveKit voice/video session; behaviour follows the web client's `rtc/state.tsx`.
class VoiceManager extends ChangeNotifier {
  VoiceManager(this.store, this.settings, this.sounds) {
    keybinds = VoiceKeybindController(
      settings,
      inCall: () => inCall,
      pushToTalkMode: () => pushToTalk,
      canSpeak: () => speakingPermission,
      canListen: () => listenPermission,
      setPushToTalk: setPushToTalk,
      setPushToMute: setPushToMute,
      toggleMute: toggleMute,
      toggleDeafen: toggleDeafen,
    );
    _lastInputMode = settings.inputMode;
    _lastAudioInput = settings.audioInput;
    _lastVideoInput = settings.videoInput;
    _lastAudioOutput = settings.audioOutput;
    _lastEchoCancellation = settings.echoCancellation;
    _lastAutoGainControl = settings.autoGainControl;
    _lastNoiseSuppression = settings.noiseSuppression;
    settings.addListener(_applySettings);
    CallService.listen(_onCallServiceEvent);
    _storeEventsSub = store.events.listen(_onStoreEvent);
    store.addListener(_enforceVoiceRestrictions);
  }

  StreamSubscription<Json>? _storeEventsSub;

  /// Server-initiated voice moderation targeting the local user: force-moves
  /// carry a fresh join token, and a moderator disconnect surfaces as a
  /// VoiceChannelLeave for ourselves.
  void _onStoreEvent(Json e) {
    switch (e['type']) {
      case 'UserMoveVoiceChannel':
        final to = e['to'] as String?;
        final url = e['url'] as String?;
        final token = e['token'] as String?;
        // Only follow the move when actually in a call — a hangup racing the
        // moderator's move must not yank the user back into voice.
        if (to == null || !inCall) return;
        if (url != null && token != null) {
          unawaited(connect(to, url: url, token: token));
        } else {
          // Events without a resolvable node url can never complete; treat
          // the move as a plain disconnect rather than stranding the client.
          unawaited(disconnect());
        }
      case 'VoiceChannelLeave':
        // A moderator disconnect removes us from the LiveKit room and the
        // ingress then broadcasts this leave. RoomDisconnectedEvent alone
        // only drops the state to disconnected with channelId still set,
        // leaving a stale in-call UI — reset fully here. Voluntary hangups
        // already cleared channelId, making this a no-op.
        if (e['user'] == store.userId && e['id'] == channelId) {
          unawaited(disconnect());
        }
    }
  }

  /// Mirrors server-side voice restrictions onto the local publisher: a
  /// server mute strips Speak/Video/Share permissions, so anything still
  /// published without its permission is unpublished immediately. The SFU
  /// rejects the publishing too — this keeps the local mic/camera state
  /// honest instead of silently talking to nobody.
  void _enforceVoiceRestrictions() {
    if (state != VoiceState.connected) return;
    final local = room?.localParticipant;
    if (local == null) return;
    // The mic sync runs in both directions: losing Speak force-unpublishes
    // (rather than early-returning with the track live), and regaining it
    // resumes publishing when micOn intent is still set — mirroring how a
    // lifted server-mute behaves. It no-ops when state already matches.
    unawaited(_syncMicrophone());
    var changed = false;
    if (!cameraPermission && video) {
      unawaited(local.setCameraEnabled(false));
      changed = true;
    }
    if (!screensharePermission && screenshare) {
      unawaited(local.setScreenShareEnabled(false));
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Hang-up / mute actions from the Android ongoing-call notification.
  void _onCallServiceEvent(String event) {
    switch (event) {
      case 'hangup':
        disconnect();
      case 'toggleMute':
        toggleMute();
    }
  }

  void _syncCallService() {
    final c = channelId == null ? null : store.channels[channelId!];
    if (c == null) {
      CallService.stop();
    } else {
      CallService.start(channelId!, store.channelName(c));
      CallService.setMicMuted(!microphone);
    }
  }

  final ClientStore store;
  final SettingsStore settings;
  final SoundService sounds;
  late final VoiceKeybindController keybinds;

  Room? room;
  EventsListener<RoomEvent>? _listener;
  String? channelId;
  VoiceState state = VoiceState.ready;
  VoiceLayout? layout;
  String? focusId;
  bool showBar = true;
  final Set<String> speaking = {};
  final ValueNotifier<String?> lastError = ValueNotifier(null);
  /// Participants whose screenshare the user has chosen to watch. Shares
  /// are opt-in: video and share-audio stay unsubscribed (no bandwidth)
  /// until the user clicks Watch Stream, like Discord.
  final Set<String> _watching = {};
  Timer? _pushToTalkTimer;
  bool pushToTalkActive = false;
  bool pushToMuteActive = false;
  Future<void> _micSync = Future.value();
  int _connectGeneration = 0;
  String? _lastInputMode;
  String? _lastAudioInput;
  String? _lastVideoInput;
  String? _lastAudioOutput;
  bool _lastEchoCancellation = true;
  bool _lastAutoGainControl = true;
  String _lastNoiseSuppression = '';
  bool _restartingMic = false;
  bool _restartingCamera = false;
  bool _micRestartDirty = false;
  bool _cameraRestartDirty = false;

  /// Capture options reflecting the current settings. Passed explicitly on
  /// every (re)enable so mid-call settings changes apply to tracks started
  /// later; the Room-level defaults captured at connect time would go stale.
  AudioCaptureOptions _audioCaptureOptions() => AudioCaptureOptions(
    deviceId: settings.audioInput,
    echoCancellation: settings.echoCancellation,
    noiseSuppression: settings.noiseSuppression != 'disabled',
    autoGainControl: settings.autoGainControl,
  );

  CameraCaptureOptions _cameraCaptureOptions() => CameraCaptureOptions(
    deviceId: settings.videoInput,
    params: VideoParametersPresets.h720_169,
  );

  bool get inCall => channelId != null && state != VoiceState.ready;
  bool get connected => state == VoiceState.connected;
  bool get connecting => state == VoiceState.connecting;
  bool get microphone => settings.micOn && !settings.deafen;
  bool get pushToTalk => settings.inputMode == 'push_to_talk';
  bool get _keysAllowMic =>
      pushToTalk ? pushToTalkActive : !pushToMuteActive;
  bool get transmitting => microphone && _keysAllowMic;
  bool get deafened => settings.deafen;
  bool get video => room?.localParticipant?.isCameraEnabled() ?? false;
  bool get screenshare =>
      room?.localParticipant?.isScreenShareEnabled() ?? false;
  bool get screenShareSupported =>
      !(kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS));
  String? get error => lastError.value;

  bool get speakingPermission =>
      channelId != null && store.can(channelId!, Perm.speak);
  bool get listenPermission =>
      channelId != null && store.can(channelId!, Perm.listen);

  /// Mirrors the SFU's AllowedSources rule: the legacy Video bit enables both
  /// camera and screenshare, while the newer Share* keys gate each source
  /// individually. Server mutes strip all of them.
  bool get cameraPermission =>
      channelId != null &&
      (store.can(channelId!, Perm.video) ||
          store.can(channelId!, Perm.shareCamera));
  bool get screensharePermission =>
      channelId != null &&
      (store.can(channelId!, Perm.video) ||
          store.can(channelId!, Perm.shareScreen));

  List<Participant> get participants => [
    if (room?.localParticipant != null) room!.localParticipant!,
    ...?room?.remoteParticipants.values,
  ];

  /// Camera tiles (with placeholders) plus any screenshare tiles, like `useTracks` on web.
  List<VoiceTile> get tiles {
    final out = <VoiceTile>[];
    for (final p in participants) {
      TrackPublication? cam;
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.camera) cam = pub;
      }
      out.add(VoiceTile(p, TrackSource.camera, cam));
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.screenShareVideo) {
          out.add(VoiceTile(p, TrackSource.screenShareVideo, pub));
        }
      }
    }
    return out;
  }

  VoiceTile? get focusTile {
    final id = focusId;
    if (id == null) return null;
    for (final t in tiles) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Whether the call card should be shown for a channel.
  bool showCard(Map<String, dynamic> channel) {
    final id = channel['_id'] as String;
    return store.isVoice(channel) &&
        (channelId == id ||
            channel['channel_type'] == 'TextChannel' ||
            (store.voiceStates[id]?.isNotEmpty ?? false));
  }

  Future<String?> _probeNode() async {
    final nodes =
        ((store.api.config?.services['voice'] as Map?)?['nodes'] as List?) ??
        const [];
    if (nodes.isEmpty) return null;
    final completer = Completer<String?>();
    var pending = nodes.length;
    for (final n in nodes) {
      final node = n as Map;
      sendRequest(
            'GET',
            (node['url'] as String).replaceFirst('wss', 'https'),
          )
          .then((_) {
            if (!completer.isCompleted) {
              completer.complete(node['name'] as String?);
            }
          })
          .catchError((_) {
            if (--pending == 0 && !completer.isCompleted) {
              completer.complete(null);
            }
            return null;
          });
    }
    return completer.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () => null,
    );
  }

  /// [url]/[token] are the server-issued credentials carried by a
  /// UserMoveVoiceChannel event: the move already joined the target channel
  /// server-side, so following it skips probing and re-joining (a second
  /// join_call would mint a redundant entry in the voice state).
  Future<void> connect(String channel, {String? url, String? token}) async {
    await disconnect(playSound: false);
    final generation = ++_connectGeneration;
    bool current() => generation == _connectGeneration;

    channelId = channel;
    state = VoiceState.connecting;
    lastError.value = null;
    notifyListeners();
    try {
      final isMove = url != null && token != null;
      final String authUrl;
      final String authToken;
      if (isMove) {
        authUrl = url;
        authToken = token;
      } else {
        final node = await _probeNode();
        if (!current()) return;
        final auth = await store.joinCall(channel, node: node);
        if (!current()) return;
        authUrl = auth.url;
        authToken = auth.token;
      }
      final r = Room(
        roomOptions: RoomOptions(
          adaptiveStream: true,
          dynacast: true,
          defaultAudioCaptureOptions: _audioCaptureOptions(),
          defaultCameraCaptureOptions: _cameraCaptureOptions(),
          defaultVideoPublishOptions: const VideoPublishOptions(
            videoEncoding: VideoEncoding(maxBitrate: 1700000, maxFramerate: 30),
          ),
        ),
      );
      room = r;
      r.addListener(_onRoomChanged);
      _listener = r.createListener()
        ..on<ActiveSpeakersChangedEvent>((e) {
          speaking
            ..clear()
            ..addAll(e.speakers.map((s) => s.identity));
          notifyListeners();
        })
        ..on<ParticipantConnectedEvent>((_) => sounds.play('userJoinVoice'))
        ..on<ParticipantDisconnectedEvent>((e) {
          _watching.remove(e.participant.sid);
          sounds.play('userLeaveVoice');
        })
        ..on<TrackPublishedEvent>((e) {
          final pub = e.publication;
          if (pub.source == TrackSource.screenShareVideo) {
            sounds.play('streamStart');
            // Screenshares are opt-in — only subscribe when the user has
            // chosen to watch this participant's stream.
            if (_watching.contains(e.participant.sid)) pub.subscribe();
          } else if (pub.source == TrackSource.screenShareAudio) {
            if (_watching.contains(e.participant.sid)) pub.subscribe();
          } else if (pub.kind == TrackType.AUDIO) {
            if (!settings.deafen) pub.subscribe();
          }
        })
        ..on<TrackSubscribedEvent>((e) {
          _applyVolumes();
        })
        ..on<TrackUnpublishedEvent>((e) {
          if (e.publication.source == TrackSource.screenShareVideo) {
            sounds.play('streamEnd');
          }
        })
        ..on<RoomReconnectingEvent>((_) {
          state = VoiceState.reconnecting;
          notifyListeners();
        })
        ..on<RoomReconnectedEvent>((_) {
          state = VoiceState.connected;
          notifyListeners();
        })
        ..on<RoomDisconnectedEvent>((_) {
          if (room == r) {
            state = VoiceState.disconnected;
            notifyListeners();
          }
        });
      await r.connect(
        authUrl,
        authToken,
        connectOptions: const ConnectOptions(autoSubscribe: false),
      );
      if (!current()) {
        try {
          await r.disconnect();
          await r.dispose();
        } catch (_) {}
        return;
      }
      state = VoiceState.connected;
      _syncCallService();
      for (final p in r.remoteParticipants.values) {
        for (final pub in p.trackPublications.values) {
          if (pub.source == TrackSource.screenShareVideo ||
              pub.source == TrackSource.screenShareAudio) {
            if (_watching.contains(p.sid)) pub.subscribe();
          } else if (pub.kind == TrackType.AUDIO && !settings.deafen) {
            pub.subscribe();
          }
        }
      }
      await _selectConfiguredAudioOutput();
      if (!current()) return;
      await _syncMicrophone();
      if (!current()) return;
      sounds.play(isMove ? 'userMoved' : 'userJoinVoice');
    } catch (e) {
      if (!current()) return;
      _report(e);
      await disconnect(playSound: false);
    } finally {
      if (current()) notifyListeners();
    }
  }

  Future<void> disconnect({bool playSound = true}) async {
    _connectGeneration++;
    _pushToTalkTimer?.cancel();
    pushToTalkActive = false;
    pushToMuteActive = false;
    keybinds.releaseAll();
    final r = room;
    final was = inCall;
    room = null;
    channelId = null;
    state = VoiceState.ready;
    layout = null;
    focusId = null;
    speaking.clear();
    _watching.clear();
    _listener?.dispose();
    _listener = null;
    r?.removeListener(_onRoomChanged);
    try {
      await r?.disconnect();
      await r?.dispose();
    } catch (_) {}
    if (was && playSound) sounds.play('userLeaveVoice');
    CallService.stop();
    notifyListeners();
  }

  void _onRoomChanged() {
    // A focused tile that no longer exists is cleared, as on web.
    if (focusId != null && focusTile == null) focusId = null;
    // Speaker updates can lag or be dropped on some SFU versions — derive
    // the speaking set from participant state as well.
    final active = participants
        .where((p) => p.isSpeaking)
        .map((p) => p.identity)
        .toSet();
    if (!setEquals(speaking, active)) {
      speaking
        ..clear()
        ..addAll(active);
    }
    _applyVolumes();
    notifyListeners();
  }

  void _applySettings() {
    final inputMode = settings.inputMode;
    if (_lastInputMode != inputMode) {
      _lastInputMode = inputMode;
      _pushToTalkTimer?.cancel();
      pushToTalkActive = false;
      pushToMuteActive = false;
      _syncMicrophone();
      notifyListeners();
    }

    // Voice/video device and processing changes apply immediately to the
    // live call — requiring a rejoin was a frequent complaint. When the
    // relevant track is not currently published there is nothing to
    // restart; the fresh options are picked up the next time the track is
    // enabled because every enable passes them explicitly.
    final micRelevantChanged =
        _lastAudioInput != settings.audioInput ||
        _lastEchoCancellation != settings.echoCancellation ||
        _lastNoiseSuppression != settings.noiseSuppression ||
        _lastAutoGainControl != settings.autoGainControl;
    if (micRelevantChanged) {
      _lastAudioInput = settings.audioInput;
      _lastEchoCancellation = settings.echoCancellation;
      _lastNoiseSuppression = settings.noiseSuppression;
      _lastAutoGainControl = settings.autoGainControl;
      unawaited(_restartMicrophoneWithCurrentOptions());
    }
    if (_lastVideoInput != settings.videoInput) {
      _lastVideoInput = settings.videoInput;
      unawaited(_restartCameraWithCurrentOptions());
    }
    if (_lastAudioOutput != settings.audioOutput) {
      _lastAudioOutput = settings.audioOutput;
      unawaited(_selectConfiguredAudioOutput());
    }
    _applyVolumes();
  }

  Future<void> _restartMicrophoneWithCurrentOptions() async {
    if (_restartingMic) {
      // A restart is in flight — mark dirty so it re-runs with the newest
      // options once the current one settles.
      _micRestartDirty = true;
      return;
    }
    final track = room?.localParticipant?.audioTrackPublications
        .where((p) => p.source == TrackSource.microphone)
        .map((p) => p.track)
        .whereType<LocalAudioTrack>()
        .firstOrNull;
    if (track == null) return;
    _restartingMic = true;
    try {
      await track.restartTrack(_audioCaptureOptions());
    } catch (e) {
      _report(e);
    } finally {
      _restartingMic = false;
    }
    if (_micRestartDirty) {
      _micRestartDirty = false;
      unawaited(_restartMicrophoneWithCurrentOptions());
    }
  }

  Future<void> _restartCameraWithCurrentOptions() async {
    if (_restartingCamera) {
      _cameraRestartDirty = true;
      return;
    }
    final track = room?.localParticipant?.videoTrackPublications
        .where((p) => p.source == TrackSource.camera)
        .map((p) => p.track)
        .whereType<LocalVideoTrack>()
        .firstOrNull;
    if (track == null) return;
    _restartingCamera = true;
    try {
      await track.restartTrack(_cameraCaptureOptions());
    } catch (e) {
      _report(e);
    } finally {
      _restartingCamera = false;
    }
    if (_cameraRestartDirty) {
      _cameraRestartDirty = false;
      unawaited(_restartCameraWithCurrentOptions());
    }
  }

  Future<void> _selectConfiguredAudioOutput() async {
    final wanted = settings.audioOutput;
    if (wanted == null) return;
    try {
      final outs = await Hardware.instance.audioOutputs();
      final match = outs.where((d) => d.deviceId == wanted);
      if (match.isNotEmpty) {
        await Hardware.instance.selectAudioOutput(match.first);
      }
    } catch (_) {}
  }

  Future<void> _syncMicrophone() {
    return _micSync = _micSync
        .then((_) async {
          final r = room;
          if (r == null || state != VoiceState.connected) {
            return;
          }
          // A revoked Speak permission (server mute) must actively disable
          // the mic, not just skip syncing — early-returning here would
          // leave an already-published mic track live.
          final enabled = speakingPermission &&
              settings.micOn &&
              !settings.deafen &&
              _keysAllowMic;
          if ((r.localParticipant?.isMicrophoneEnabled() ?? false) ==
              enabled) {
            return;
          }
          try {
            await r.localParticipant?.setMicrophoneEnabled(
              enabled,
              audioCaptureOptions: _audioCaptureOptions(),
            );
          } catch (e) {
            if (enabled) {
              settings.micOn = false;
              lastError.value =
                  'Microphone unavailable — check the app\'s microphone permission.';
            }
            rethrow;
          }
        })
        .catchError((e) {
          _report(e);
        });
  }

  void setPushToTalk(bool held) {
    _pushToTalkTimer?.cancel();
    if (held) {
      if (!pushToTalk || pushToTalkActive) return;
      pushToTalkActive = true;
      _syncMicrophone();
      notifyListeners();
    } else if (pushToTalkActive) {
      _pushToTalkTimer = Timer(
        Duration(milliseconds: settings.pushToTalkReleaseDelay),
        () {
          pushToTalkActive = false;
          _syncMicrophone();
          notifyListeners();
        },
      );
    }
  }

  void setPushToMute(bool held) {
    if (held && pushToTalk) return;
    if (pushToMuteActive == held) return;
    pushToMuteActive = held;
    _syncMicrophone();
    notifyListeners();
  }

  void _applyVolumes() {
    final r = room;
    if (r == null || kIsWeb) return;
    for (final p in r.remoteParticipants.values) {
      for (final pub in p.audioTrackPublications) {
        final track = pub.track;
        if (track is! RemoteAudioTrack) continue;
        final screen = pub.source == TrackSource.screenShareAudio;
        final muted = screen
            ? settings.screenShareMuted(p.identity)
            : settings.userMuted(p.identity);
        final vol = screen
            ? settings.screenShareVolume(p.identity)
            : settings.userVolume(p.identity);
        try {
          rtc.Helper.setVolume(
            muted ? 0 : (vol * settings.outputVolume).clamp(0, 10).toDouble(),
            track.mediaStreamTrack,
          );
        } catch (_) {}
      }
    }
  }

  void _report(Object e) {
    final s = e.toString();
    if (s.contains('NotAllowed')) return;
    lastError.value = s;
  }

  // ---- controls ----

  Future<void> toggleDeafen({bool fromMute = false}) async {
    final r = room;
    if (r == null) return;
    try {
      final next = !settings.deafen;
      settings.deafen = next;
      if (fromMute) settings.micOn = true;
      for (final p in r.remoteParticipants.values) {
        for (final pub in p.audioTrackPublications) {
          // Share audio stays gated behind the watch opt-in even when
          // undeafening — only microphone audio is always live.
          final shareAudio = pub.source == TrackSource.screenShareAudio;
          if (next) {
            await pub.unsubscribe();
          } else if (!shareAudio || _watching.contains(p.sid)) {
            await pub.subscribe();
          }
        }
      }
      await _syncMicrophone();
      sounds.play(next ? 'deafen' : 'undeafen');
    } catch (e) {
      _report(e);
    }
    CallService.setMicMuted(!microphone);
    notifyListeners();
  }

  Future<void> toggleMute() async {
    if (settings.deafen) return toggleDeafen(fromMute: true);
    final r = room;
    if (r == null) return;
    settings.micOn = !settings.micOn;
    sounds.play(settings.micOn ? 'unmute' : 'mute');
    await _syncMicrophone();
    CallService.setMicMuted(!microphone);
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    final r = room;
    if (r == null) return;
    // Turning the camera off is always allowed; turning it on requires the
    // publish permission.
    if (!video && !cameraPermission) return;
    try {
      await r.localParticipant?.setCameraEnabled(
        !video,
        cameraCaptureOptions: _cameraCaptureOptions(),
      );
    } catch (e) {
      _report(e);
    }
    notifyListeners();
  }

  Future<void> switchCamera() async {
    final devices = (await Hardware.instance.videoInputs())
        .where((d) => d.deviceId != 'default')
        .toList();
    if (devices.length < 2) return;
    final cam = room?.localParticipant?.videoTrackPublications
        .where((p) => p.source == TrackSource.camera)
        .map((p) => p.track)
        .whereType<LocalVideoTrack>()
        .firstOrNull;
    final current = cam?.currentOptions.deviceId;
    final idx = devices.indexWhere((d) => d.deviceId == current);
    final next = devices[(idx + 1) % devices.length];
    await cam?.restartTrack(
      CameraCaptureOptions(
        deviceId: next.deviceId,
        params: VideoParametersPresets.h720_169,
      ),
    );
    notifyListeners();
  }

  // Tracked parameters of the active screenshare so it can be reconfigured
  // mid-share without forcing the user to start over.
  String? _shareSourceId;
  String _shareQuality = 'low';
  bool _shareAudio = false;

  /// The publication carrying the share's system-audio capture, if the
  /// current share was started with audio.
  LocalTrackPublication? _screenShareAudioPublication() {
    for (final pub
        in room?.localParticipant?.audioTrackPublications ?? const []) {
      if (pub.source == TrackSource.screenShareAudio) return pub;
    }
    return null;
  }

  /// Whether share audio is currently audible to remote participants.
  bool get screenShareAudioActive {
    final pub = _screenShareAudioPublication();
    return pub != null && !pub.muted;
  }

  Future<void> stopScreenshare() async {
    try {
      await room?.localParticipant?.setScreenShareEnabled(false);
      sounds.play('streamEnd');
    } catch (e) {
      _report(e);
    }
    notifyListeners();
  }

  Future<void> startScreenshare({
    String? sourceId,
    required String quality,
    required bool audio,
  }) async {
    final r = room;
    if (r == null || !screensharePermission) return;
    final params = switch (quality) {
      'ultra' => VideoParametersPresets.h2160_169,
      'high' => VideoParametersPresets.h1080_169,
      'text' => VideoParametersPresets.screenShareH1080FPS15,
      _ => VideoParametersPresets.h720_169,
    };
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        // Android screen capture needs the MediaProjection consent prompt plus a
        // foreground service so capture survives while the app is backgrounded.
        if (!await rtc.Helper.requestCapturePermission()) return;
        const androidConfig = FlutterBackgroundAndroidConfig(
          notificationTitle: 'DawnChat',
          notificationText: 'DawnChat is sharing your screen.',
          notificationImportance: AndroidNotificationImportance.normal,
        );
        await FlutterBackground.initialize(androidConfig: androidConfig);
        if (!FlutterBackground.isBackgroundExecutionEnabled) {
          await FlutterBackground.enableBackgroundExecution();
        }
      }
      await r.localParticipant?.setScreenShareEnabled(
        true,
        captureScreenAudio: audio,
        screenShareCaptureOptions: ScreenShareCaptureOptions(
          sourceId: sourceId,
          captureScreenAudio: audio,
          params: params,
          maxFrameRate: quality == 'text' ? 5 : 30,
        ),
      );
      _shareSourceId = sourceId;
      _shareQuality = quality;
      _shareAudio = audio;
      if (audio) {
        unawaited(_excludeOwnAudioFromShare());
        // When the OS-level capture can't start (e.g. Windows process
        // loopback activation failing on systems with virtual audio
        // drivers), the pipeline silently drops the audio track instead
        // of erroring — detect that and tell the user rather than
        // letting them believe they're sharing audio.
        final hasAudioTrack =
            r.localParticipant?.trackPublications.values.any((pub) =>
                    pub.source == TrackSource.screenShareAudio &&
                    pub.track != null) ??
                false;
        // Only check on native — on web a missing audio track usually
        // means the user deliberately declined audio in the browser's
        // own picker, which needs no warning.
        if (!kIsWeb && !hasAudioTrack) {
          _shareAudio = false;
          lastError.value =
              'Screen audio could not be captured on this system — sharing video only.';
        }
      }
      sounds.play('streamStart');
    } catch (e) {
      _report(e);
    }
    notifyListeners();
  }

  /// Current share parameters, for pre-filling the reconfiguration UI.
  (String? sourceId, String quality, bool audio) get screenshareParams =>
      (_shareSourceId, _shareQuality, _shareAudio);

  /// Ask the capture pipeline to leave DawnChat's own audio out of the
  /// shared system mix, so remote participants don't hear the call echoed
  /// back through the share. On web this maps to the restrictOwnAudio
  /// constrainable property (Chrome 141+); browsers that don't know it
  /// ignore unknown constraints. On Windows desktop the loopback capturer
  /// already excludes this process natively, making this a no-op there.
  Future<void> _excludeOwnAudioFromShare() async {
    final pub = _screenShareAudioPublication();
    final track = pub?.track;
    if (track == null) return;
    try {
      await track.mediaStreamTrack.applyConstraints({
        'restrictOwnAudio': true,
      });
    } catch (_) {
      // Platforms without support for the constraint throw or reject —
      // capture still works, just without self-exclusion.
    }
  }

  /// Toggle the share's system audio without interrupting the video. When
  /// the share was started without audio there is no audio track to unmute,
  /// so enabling audio then requires reconfiguring the share.
  Future<void> toggleScreenShareAudio() async {
    final pub = _screenShareAudioPublication();
    if (pub == null) {
      // No audio track exists — enabling audio means restarting the share.
      await changeScreenshare(audio: true);
      return;
    }
    try {
      if (pub.muted) {
        await pub.unmute(stopOnMute: false);
      } else {
        await pub.mute(stopOnMute: false);
      }
    } catch (e) {
      _report(e);
    }
    notifyListeners();
  }

  /// Restart the active share with new parameters, preserving any not
  /// specified. [newSourceId] replaces the capture source only when
  /// non-null. The video blips for a moment — OS-level capture cannot
  /// hot-swap sources — but the user stays in the call.
  Future<void> changeScreenshare({
    String? newSourceId,
    String? quality,
    bool? audio,
  }) async {
    if (!screenshare) return;
    final nextAudio = audio ?? _shareAudio;
    final nextQuality = quality ?? _shareQuality;
    final nextSource = newSourceId ?? _shareSourceId;
    await stopScreenshare();
    if (!connected) return;
    await startScreenshare(
      sourceId: nextSource,
      quality: nextQuality,
      audio: nextAudio,
    );
  }

  /// Whether the user has opted in to watching this participant's stream.
  bool isWatching(String participantSid) => _watching.contains(participantSid);

  /// Opt in to a remote screenshare: subscribes the video and share-audio
  /// tracks so bandwidth only flows for streams actually being watched.
  Future<void> watchStream(Participant participant) async {
    if (participant is! RemoteParticipant) return;
    _watching.add(participant.sid);
    for (final pub in participant.trackPublications.values) {
      if (pub.source == TrackSource.screenShareVideo ||
          pub.source == TrackSource.screenShareAudio) {
        try {
          await pub.subscribe();
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  /// Stop watching: unsubscribes the stream's tracks so no bandwidth is
  /// consumed by a share nobody is looking at.
  Future<void> stopWatching(Participant participant) async {
    if (participant is! RemoteParticipant) return;
    _watching.remove(participant.sid);
    for (final pub in participant.trackPublications.values) {
      if (pub.source == TrackSource.screenShareVideo ||
          pub.source == TrackSource.screenShareAudio) {
        try {
          await pub.unsubscribe();
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  void toggleLayout(VoiceLayout l) {
    layout = layout == l ? null : l;
    notifyListeners();
  }

  void resetLayout() {
    layout = null;
    notifyListeners();
  }

  void toggleFocus([VoiceTile? t]) {
    final id = t?.id;
    focusId = (focusId == id || tiles.length < 2) ? null : id;
    notifyListeners();
  }

  void toggleShowBar() {
    showBar = !showBar;
    notifyListeners();
  }

  bool isFocus(VoiceTile t) => t.id == focusId;

  @override
  void dispose() {
    _storeEventsSub?.cancel();
    store.removeListener(_enforceVoiceRestrictions);
    settings.removeListener(_applySettings);
    keybinds.dispose();
    disconnect(playSound: false);
    super.dispose();
  }
}
