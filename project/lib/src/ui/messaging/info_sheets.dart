import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../core/json.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../profile/profile.dart';
import '../widgets.dart';
import 'markdown_view.dart';

/// Shows the people who reacted with [emoji] on [message].
///
/// The Go API exposes reactions as `emoji -> [user ids]` on the message
/// object; there is no separate reaction-list endpoint. This sheet therefore
/// uses the live message payload and lazily fills missing user objects through
/// `GET /users/{id}`.
Future<void> showReactionInfoSheet(
  BuildContext context,
  Json message,
  String emoji, {
  String? serverId,
}) {
  final content = _ReactionInfoView(
    channelId: message['channel'] as String,
    messageId: message['_id'] as String,
    emoji: emoji,
    serverId: serverId,
  );
  final sc = screenClassOf(MediaQuery.sizeOf(context));
  if (sc == ScreenClass.desktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 560),
          child: content,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .72,
        ),
        child: content,
      ),
    ),
  );
}

class _ReactionInfoView extends StatefulWidget {
  const _ReactionInfoView({
    required this.channelId,
    required this.messageId,
    required this.emoji,
    this.serverId,
  });
  final String channelId;
  final String messageId;
  final String emoji;
  final String? serverId;

  @override
  State<_ReactionInfoView> createState() => _ReactionInfoViewState();
}

class _ReactionInfoViewState extends State<_ReactionInfoView> {
  final _requested = <String>{};
  bool _removing = false;

  List<String> _users(ClientStore store) {
    final message = store.messageById(widget.channelId, widget.messageId);
    final reactions = (message?['reactions'] as Map?)?.cast<String, dynamic>();
    return ((reactions?[widget.emoji] as List?) ?? const [])
        .cast<String>()
        .toSet()
        .toList();
  }

  void _fetchMissing(ClientStore store, List<String> ids) {
    for (final id in ids) {
      if (store.user(id) != null || !_requested.add(id)) continue;
      store.fetchUser(id).catchError((_) => const <String, dynamic>{});
    }
  }

  Future<void> _removeOwn(ClientStore store) async {
    if (_removing) return;
    setState(() => _removing = true);
    try {
      await store.react(
        widget.channelId,
        widget.messageId,
        widget.emoji,
        false,
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final ids = _users(store);
    _fetchMissing(store, ids);
    final own = store.userId;
    final emojiName = store.emojis[widget.emoji]?['name'] as String?;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
          child: Row(
            spacing: Gap.md,
            children: [
              EmojiView(widget.emoji, size: 34),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      emojiName != null ? ':$emojiName:' : widget.emoji,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      ids.length == 1
                          ? '1 reaction'
                          : '${ids.length} reactions',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (ids.isEmpty)
          Padding(
            padding: const EdgeInsets.all(Gap.xl),
            child: Text(
              tr('Nobody has reacted with this emoji yet.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          )
        else
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: ids.length,
              itemBuilder: (context, i) {
                final id = ids[i];
                final user = store.user(id);
                final display = store.displayName(
                  id,
                  server: widget.serverId,
                );
                final username = user?['username'] as String?;
                final isOwn = id == own;
                return ListTile(
                  leading: UserAvatar(userId: id, size: 36),
                  title: Text(display, overflow: TextOverflow.ellipsis),
                  subtitle: username != null && username != display
                      ? Text('@$username', overflow: TextOverflow.ellipsis)
                      : null,
                  trailing: isOwn
                      ? TextButton.icon(
                          onPressed: _removing ? null : () => _removeOwn(store),
                          icon: const Icon(Icons.remove_circle_outline, size: 18),
                          label: Text(tr('Remove')),
                        )
                      : null,
                  onTap: () => showUserProfile(context, id, serverId: widget.serverId),
                );
              },
            ),
          ),
      ],
    );
  }
}

