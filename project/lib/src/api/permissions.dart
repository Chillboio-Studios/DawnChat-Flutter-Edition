import '../core/json.dart';

/// Permission wire keys.
///
/// The API transmits permissions as sparse key/value maps instead of bitfields:
///   - grants:    { "com.dawnchat.permissions.SendMessage": true, ... }
///   - overrides: { "com.dawnchat.permissions.SendMessage": true | false, ... }
///     (true = allow, false = deny, absent = inherit)
///
/// The constants below are the exact wire keys; unknown keys from newer
/// servers flow through the set algebra harmlessly.
class Perm {
  static const manageChannel = 'com.dawnchat.permissions.ManageChannel';
  static const manageServer = 'com.dawnchat.permissions.ManageServer';
  static const managePermissions = 'com.dawnchat.permissions.ManagePermissions';
  static const manageRole = 'com.dawnchat.permissions.ManageRole';
  static const manageCustomisation =
      'com.dawnchat.permissions.ManageCustomisation';
  static const kickMembers = 'com.dawnchat.permissions.KickMembers';
  static const banMembers = 'com.dawnchat.permissions.BanMembers';
  static const timeoutMembers = 'com.dawnchat.permissions.TimeoutMembers';
  static const assignRoles = 'com.dawnchat.permissions.AssignRoles';
  static const changeNickname = 'com.dawnchat.permissions.ChangeNickname';
  static const manageNicknames = 'com.dawnchat.permissions.ManageNicknames';
  static const changeAvatar = 'com.dawnchat.permissions.ChangeAvatar';
  static const removeAvatars = 'com.dawnchat.permissions.RemoveAvatars';
  static const viewChannel = 'com.dawnchat.permissions.ViewChannel';
  static const readMessageHistory =
      'com.dawnchat.permissions.ReadMessageHistory';
  static const sendMessage = 'com.dawnchat.permissions.SendMessage';
  static const manageMessages = 'com.dawnchat.permissions.ManageMessages';
  static const manageWebhooks = 'com.dawnchat.permissions.ManageWebhooks';
  static const inviteOthers = 'com.dawnchat.permissions.InviteOthers';
  static const sendEmbeds = 'com.dawnchat.permissions.SendEmbeds';
  static const uploadFiles = 'com.dawnchat.permissions.UploadFiles';
  static const masquerade = 'com.dawnchat.permissions.Masquerade';
  static const react = 'com.dawnchat.permissions.React';
  static const connect = 'com.dawnchat.permissions.Connect';
  static const speak = 'com.dawnchat.permissions.Speak';
  static const video = 'com.dawnchat.permissions.Video';
  static const muteMembers = 'com.dawnchat.permissions.MuteMembers';
  static const deafenMembers = 'com.dawnchat.permissions.DeafenMembers';
  static const moveMembers = 'com.dawnchat.permissions.MoveMembers';
  static const listen = 'com.dawnchat.permissions.Listen';
  static const mentionEveryone = 'com.dawnchat.permissions.MentionEveryone';
  static const mentionRoles = 'com.dawnchat.permissions.MentionRoles';
  static const bypassSlowmode = 'com.dawnchat.permissions.BypassSlowmode';
  static const viewAuditLogs = 'com.dawnchat.permissions.ViewAuditLogs';
  static const useExternalEmojis =
      'com.dawnchat.permissions.UseExternalEmojis';
  static const shareScreen = 'com.dawnchat.permissions.ShareScreen';
  static const shareCamera = 'com.dawnchat.permissions.ShareCamera';
  static const disconnectMembers =
      'com.dawnchat.permissions.DisconnectMembers';

  /// Every permission key this client knows about. "Grant all" semantics are
  /// the universe of known keys; keys newer than the client are additive
  /// grants on the server side and flow through sets regardless.
  static final all = <String>{
    manageChannel,
    manageServer,
    managePermissions,
    manageRole,
    manageCustomisation,
    kickMembers,
    banMembers,
    timeoutMembers,
    assignRoles,
    changeNickname,
    manageNicknames,
    changeAvatar,
    removeAvatars,
    viewChannel,
    readMessageHistory,
    sendMessage,
    manageMessages,
    manageWebhooks,
    inviteOthers,
    sendEmbeds,
    uploadFiles,
    masquerade,
    react,
    connect,
    speak,
    video,
    muteMembers,
    deafenMembers,
    moveMembers,
    listen,
    mentionEveryone,
    mentionRoles,
    bypassSlowmode,
    viewAuditLogs,
    useExternalEmojis,
    shareScreen,
    shareCamera,
    disconnectMembers,
  };

  /// Default permissions of a user in a DM/group.
  static const dmDefault = <String>{
    viewChannel,
    readMessageHistory,
    sendMessage,
    sendEmbeds,
    uploadFiles,
    react,
    connect,
    speak,
    video,
    shareScreen,
    shareCamera,
    listen,
    inviteOthers,
  };

  /// Permissions retained while timed out.
  static const allowInTimeout = <String>{viewChannel, readMessageHistory};
}

/// Granted keys out of a sparse wire grant map (true entries only).
Set<String> _grants(Object? v) {
  final out = <String>{};
  if (v is Map) {
    v.forEach((key, value) {
      if (value == true && key is String) out.add(key);
    });
  }
  return out;
}

/// Apply a sparse override map in place: true grants, false denies,
/// absent inherits. Replaces the old `(p | a) & ~d` bitfield algebra.
void _applyOverride(Set<String> perm, Object? v) {
  if (v is! Map) return;
  v.forEach((key, value) {
    if (key is! String) return;
    if (value == true) {
      perm.add(key);
    } else if (value == false) {
      perm.remove(key);
    }
  });
}

/// Mirrors backend permission resolution for a user in a channel.
/// Returns the set of granted wire permission keys.
Set<String> channelPermissions({
  required Json channel,
  required Json? server,
  required Json? member,
  required String userId,
}) {
  final type = channel['channel_type'];
  switch (type) {
    case 'SavedMessages':
      return channel['user'] == userId ? Set.of(Perm.all) : <String>{};
    case 'DirectMessage':
      return Set.of(Perm.dmDefault);
    case 'Group':
      if (channel['owner'] == userId) return Set.of(Perm.all);
      final recipients = (channel['recipients'] as List?) ?? const [];
      if (!recipients.contains(userId)) return <String>{};
      return channel['permissions'] != null
          ? _grants(channel['permissions'])
          : Set.of(Perm.dmDefault);
  }
  if (server == null) return <String>{};
  if (server['owner'] == userId) return Set.of(Perm.all);

  var p = serverPermissions(server: server, member: member);

  _applyOverride(p, channel['default_permissions']);

  final roles = ((server['roles'] as Map?) ?? const {}).cast<String, dynamic>();
  final memberRoles = ((member?['roles'] as List?) ?? const []).cast<String>();
  final ordered = memberRoles.where(roles.containsKey).toList()
    ..sort(
      (a, b) => ((roles[b]['rank'] as num?) ?? 0).compareTo(
        (roles[a]['rank'] as num?) ?? 0,
      ),
    );

  final overrides = ((channel['role_permissions'] as Map?) ?? const {})
      .cast<String, dynamic>();
  for (final id in ordered) {
    if (!overrides.containsKey(id)) continue;
    _applyOverride(p, overrides[id]);
  }

  final timeout = member?['timeout'];
  if (timeout is String &&
      DateTime.tryParse(timeout)?.isAfter(DateTime.now()) == true) {
    p = p.intersection(Perm.allowInTimeout);
  }
  return p;
}

/// Server-wide permissions (default + member roles), without channel overrides.
Set<String> serverPermissions({required Json server, required Json? member}) {
  final p = _grants(server['default_permissions']);
  final roles = ((server['roles'] as Map?) ?? const {}).cast<String, dynamic>();
  final mine = ((member?['roles'] as List?) ?? const []).cast<String>();
  final ordered = mine.where(roles.containsKey).toList()
    ..sort(
      (a, b) => ((roles[b]['rank'] as num?) ?? 0).compareTo(
        (roles[a]['rank'] as num?) ?? 0,
      ),
    );
  for (final id in ordered) {
    _applyOverride(p, roles[id]['permissions']);
  }

  final timeout = member?['timeout'];
  if (timeout is String &&
      DateTime.tryParse(timeout)?.isAfter(DateTime.now()) == true) {
    return p.intersection(Perm.allowInTimeout);
  }
  return p;
}
