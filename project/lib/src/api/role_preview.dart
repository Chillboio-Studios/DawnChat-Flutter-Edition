import '../core/json.dart';

/// Active view-as-role selection.
///
/// [roleIds] is the exact set of roles the stand-in member holds. An empty
/// list is a valid preview and means "no roles" / everyone permissions.
class RolePreviewState {
  RolePreviewState(this.serverId, Iterable<String> roleIds)
    : roleIds = List.unmodifiable(roleIds);

  final String serverId;
  final List<String> roleIds;
}

/// Whether a non-read request would mutate the server currently being
/// previewed. This mirrors stoat.js' view-as API guard: read-like endpoints
/// (`ack` and `search`, the latter being a POST for transport reasons) remain
/// available, while server-scoped writes are rejected locally before they can
/// use the real user's privileged credentials.
///
/// Unknown channels/webhooks are treated conservatively as belonging to the
/// previewed server. This intentionally errs on the side of blocking a write.
bool rolePreviewBlocksRequest({
  required String method,
  required String path,
  required String serverId,
  Object? body,
  Json? Function(String id)? channelById,
  Json? Function(String id)? emojiById,
  Json? Function(String id)? webhookById,
}) {
  final verb = method.toUpperCase();
  if (verb == 'GET' || verb == 'HEAD') return false;

  // Ack only advances the viewing user's own read cursor. Search is a read
  // even though the API uses POST to carry its query body.
  if (RegExp(r'/(ack|search)(/|$)').hasMatch(path)) return false;

  final withoutQuery = path.split('?').first;
  final segments = withoutQuery
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList();
  if (segments.length < 2) return false;

  final type = segments[0];
  final id = segments[1];
  final sub = segments.length > 2 ? segments[2] : null;

  if (type == 'servers') return id == serverId;

  if (type == 'channels') {
    // `/channels/create` creates a DM/group and is not a server mutation.
    if (id == 'create') return false;
    final channel = channelById?.call(id);
    return channel == null ? true : channel['server'] == serverId;
  }

  if (type == 'custom' && id == 'emoji') {
    if (verb == 'PUT') {
      final parent = body is Map ? body['parent'] : null;
      return parent is Map && parent['id'] == serverId;
    }
    final emoji = sub == null ? null : emojiById?.call(sub);
    if (emoji == null) return true;
    final parent = (emoji['parent'] as Map?)?.cast<String, dynamic>();
    return parent?['type'] == 'Server' && parent?['id'] == serverId;
  }

  if (type == 'webhooks') {
    final webhook = webhookById?.call(id);
    if (webhook == null) return true;
    final channelId = webhook['channel'] as String?;
    final channel = channelId == null ? null : channelById?.call(channelId);
    return channel == null ? true : channel['server'] == serverId;
  }

  if (type == 'bots' && sub == 'invite') {
    return (body as Map?)?['server'] == serverId;
  }

  // Invite objects do not reliably expose their server in the client cache;
  // match stoat.js and block invite deletion while any preview is active.
  if (type == 'invites') return verb == 'DELETE';

  return false;
}
