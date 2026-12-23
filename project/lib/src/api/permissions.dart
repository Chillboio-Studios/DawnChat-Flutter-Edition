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
  static const useExternalEmojis = 'com.dawnchat.permissions.UseExternalEmojis';
  static const shareScreen = 'com.dawnchat.permissions.ShareScreen';
  static const shareCamera = 'com.dawnchat.permissions.ShareCamera';
  static const disconnectMembers = 'com.dawnchat.permissions.DisconnectMembers';
  static const administrator = 'com.dawnchat.permissions.Administrator';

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
    administrator,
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

/// Role ids present on [server], ordered from lowest to highest priority.
///
/// Ranks are smaller for more powerful roles. Applying lower-priority
/// overrides first means the highest-priority role wins, matching the backend
/// and stoat.js permission calculator.
List<String> _rolesLowestPriorityFirst(Json server, Iterable<String> ids) {
  final roles = ((server['roles'] as Map?) ?? const {}).cast<String, dynamic>();
  final unique = <String>[];
  final seen = <String>{};
  for (final id in ids) {
    if (roles.containsKey(id) && seen.add(id)) unique.add(id);
  }
  final indexed =
      [
        for (var i = 0; i < unique.length; i++) (id: unique[i], index: i),
      ]..sort((a, b) {
        double rank(String id) =>
            (((roles[id] as Map?)?['rank']) as num?)?.toDouble() ?? 0;
        // Descending numeric rank: numerically larger ranks are lower priority
        // and must be applied first. Ties keep the member's original order.
        final byRank = rank(b.id).compareTo(rank(a.id));
        return byRank != 0 ? byRank : a.index.compareTo(b.index);
      });
  return [for (final entry in indexed) entry.id];
}

Json _previewMember(List<String> roleIds) => {
  'roles': List<String>.of(roleIds),
};

/// Server-side voice moderation restrictions, mirroring the backend's
/// applyTimeoutAndVoiceRestrictions: a server-wide voice mute strips every
/// publishing permission and a server-wide deafen strips listening. Applied
/// after all role/override resolution — even administrators are restricted,
/// while owners and privileged users bypass it through their early grant-all
/// returns above. Member rows carry can_publish/can_receive sparsely (present
/// only when false), so a missing key means unrestricted.
void _applyVoiceRestrictions(Set<String> p, Json? member) {
  if (member == null) return;
  if (member['can_publish'] == false) {
    p
      ..remove(Perm.speak)
      ..remove(Perm.video)
      ..remove(Perm.shareScreen)
      ..remove(Perm.shareCamera);
  }
  if (member['can_receive'] == false) {
    p.remove(Perm.listen);
  }
}

/// Mirrors backend permission resolution for a user in a channel.
/// Returns the set of granted wire permission keys.
///
/// When [previewRoleIds] is non-null, permissions are calculated for a
/// stand-in member holding exactly those roles (the empty list means the
/// everyone/default role). In preview mode the owner and privileged-user
/// shortcuts are deliberately suspended; this is the core of view-as-role.
/// Callers only pass preview roles for channels in the previewed server.
Set<String> channelPermissions({
  required Json channel,
  required Json? server,
  required Json? member,
  required String userId,
  bool privileged = false,
  List<String>? previewRoleIds,
}) {
  final previewing = previewRoleIds != null;
  final type = channel['channel_type'];
  switch (type) {
    case 'SavedMessages':
      return channel['user'] == userId ? Set.of(Perm.all) : <String>{};
    case 'DirectMessage':
      return Set.of(Perm.dmDefault);
    case 'Group':
      if (!previewing && (privileged || channel['owner'] == userId)) {
        return Set.of(Perm.all);
      }
      final recipients = (channel['recipients'] as List?) ?? const [];
      if (!recipients.contains(userId)) return <String>{};
      return channel['permissions'] != null
          ? _grants(channel['permissions'])
          : Set.of(Perm.dmDefault);
  }
  if (server == null) return <String>{};
  if (!previewing && (privileged || server['owner'] == userId)) {
    return Set.of(Perm.all);
  }

  final effectiveMember = previewing ? _previewMember(previewRoleIds) : member;
  var p = serverPermissions(
    server: server,
    member: effectiveMember,
    userId: userId,
    privileged: privileged,
    previewRoleIds: previewRoleIds,
  );

  // Administrators are never excluded by channel overrides: serverPermissions
  // already escalated them to every key, so all channel-level application is
  // skipped. (Owners/privileged users returned before this point.)
  final administrator = p.contains(Perm.administrator);

  if (!administrator) {
    _applyOverride(p, channel['default_permissions']);

    final memberRoles = ((effectiveMember?['roles'] as List?) ?? const [])
        .cast<String>();
    final ordered = _rolesLowestPriorityFirst(server, memberRoles);

    final overrides = ((channel['role_permissions'] as Map?) ?? const {})
        .cast<String, dynamic>();
    for (final id in ordered) {
      if (!overrides.containsKey(id)) continue;
      _applyOverride(p, overrides[id]);
    }
  }

  _applyVoiceRestrictions(p, effectiveMember);

  final timeout = effectiveMember?['timeout'];
  if (timeout is String &&
      DateTime.tryParse(timeout)?.isAfter(DateTime.now()) == true) {
    p = p.intersection(Perm.allowInTimeout);
  }
  return p;
}

/// Server-wide permissions (default + member roles), without channel overrides.
///
/// A non-null [previewRoleIds] substitutes a stand-in member and suspends the
/// owner/privileged grant-all shortcuts. Passing `const []` previews a user
/// with no roles (the server default permissions only).
Set<String> serverPermissions({
  required Json server,
  required Json? member,
  String? userId,
  bool privileged = false,
  List<String>? previewRoleIds,
}) {
  final previewing = previewRoleIds != null;
  if (!previewing &&
      (privileged || (userId != null && server['owner'] == userId))) {
    return Set.of(Perm.all);
  }

  final effectiveMember = previewing ? _previewMember(previewRoleIds) : member;
  final p = _grants(server['default_permissions']);
  final roles = ((server['roles'] as Map?) ?? const {}).cast<String, dynamic>();
  final mine = ((effectiveMember?['roles'] as List?) ?? const [])
      .cast<String>();
  final ordered = _rolesLowestPriorityFirst(server, mine);
  for (final id in ordered) {
    _applyOverride(p, roles[id]['permissions']);
  }

  // Administrator (role-only) escalates to every permission; overrides can
  // never exclude them. Timeout is member state, not a permission — it is
  // still applied below, mirroring the backend.
  final administrator = p.contains(Perm.administrator);
  if (administrator) {
    p
      ..clear()
      ..addAll(Perm.all);
  }

  _applyVoiceRestrictions(p, effectiveMember);

  final timeout = effectiveMember?['timeout'];
  if (timeout is String &&
      DateTime.tryParse(timeout)?.isAfter(DateTime.now()) == true) {
    return p.intersection(Perm.allowInTimeout);
  }
  return p;
}
