import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/json.dart';

/// Highest-priority media state of a voice participant or call.
enum VoiceStatus { none, voice, video, screenshare }

VoiceStatus strongestVoiceStatus(VoiceStatus a, VoiceStatus b) {
  int rank(VoiceStatus status) => switch (status) {
    VoiceStatus.none => 0,
    VoiceStatus.voice => 1,
    VoiceStatus.video => 2,
    VoiceStatus.screenshare => 3,
  };
  return rank(a) >= rank(b) ? a : b;
}

VoiceStatus participantVoiceStatus({
  required bool camera,
  required bool screenshare,
  bool present = true,
}) {
  if (!present) return VoiceStatus.none;
  if (screenshare) return VoiceStatus.screenshare;
  if (camera) return VoiceStatus.video;
  return VoiceStatus.voice;
}

VoiceStatus participantStateVoiceStatus(Json state) => participantVoiceStatus(
  camera: state['camera'] == true,
  screenshare: state['screensharing'] == true,
);

VoiceStatus channelVoiceStatus(Map<String, Json>? participants) {
  if (participants == null || participants.isEmpty) return VoiceStatus.none;
  var highest = VoiceStatus.voice;
  for (final participant in participants.values) {
    final status = participantStateVoiceStatus(participant);
    if (status == VoiceStatus.screenshare) return VoiceStatus.screenshare;
    if (status == VoiceStatus.video) highest = VoiceStatus.video;
  }
  return highest;
}

bool voiceCapableChannel(Json channel) =>
    channel['voice'] != null || channel['channel_type'] == 'VoiceChannel';

IconData channelIcon(Json? channel, {bool mention = false}) {
  if (channel != null && voiceCapableChannel(channel)) {
    return Icons.headset_mic;
  }
  return mention ? Icons.tag : Icons.grid_3x3;
}

VoiceStatus serverVoiceStatus(
  Iterable<Json> channels,
  Map<String, Map<String, Json>> voiceStates,
) {
  var highest = VoiceStatus.none;
  for (final channel in channels) {
    if (!voiceCapableChannel(channel)) continue;
    final status = channelVoiceStatus(voiceStates[channel['_id']]);
    if (status == VoiceStatus.screenshare) return VoiceStatus.screenshare;
    if (status == VoiceStatus.video) {
      highest = VoiceStatus.video;
    } else if (status == VoiceStatus.voice && highest == VoiceStatus.none) {
      highest = VoiceStatus.voice;
    }
  }
  return highest;
}

IconData voiceStatusIcon(VoiceStatus status) => switch (status) {
  VoiceStatus.screenshare => Icons.screen_share,
  VoiceStatus.video => Icons.video_call,
  VoiceStatus.voice => Icons.volume_up,
  VoiceStatus.none => Icons.volume_up,
};

/// Mobile and touch-first platforms are excluded, matching the web client's
/// guard against accidental joins from double taps.
bool get doubleClickJoinAvailable =>
    defaultTargetPlatform != TargetPlatform.android &&
    defaultTargetPlatform != TargetPlatform.iOS;

bool shouldJoinOnDoubleClick({
  required bool available,
  required bool enabled,
  required bool isVoice,
  required bool inCall,
  required bool canConnect,
}) => available && enabled && isVoice && !inCall && canConnect;
