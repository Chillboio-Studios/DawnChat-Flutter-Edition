import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../core/links.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../profile/profile.dart';
import '../net_image.dart';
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

/// Shows metadata for a custom or unicode emoji.
///
/// Custom emoji carry the server parent in the API payload when the emoji is
/// attached to a server. Detached emoji (and entries fetched individually by
/// id, whose Go response intentionally omits parent metadata) are labelled as
/// such rather than inventing unavailable data.
Future<void> showEmojiInfoSheet(
  BuildContext context, {
  String? customId,
  Json? emoji,
  String? unicode,
  String? unicodeName,
}) {
  final content = _EmojiInfoView(
    customId: customId,
    emoji: emoji,
    unicode: unicode,
    unicodeName: unicodeName,
  );
  final sc = screenClassOf(MediaQuery.sizeOf(context));
  if (sc == ScreenClass.desktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: content,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(child: content),
  );
}

class _EmojiInfoView extends StatefulWidget {
  const _EmojiInfoView({
    this.customId,
    this.emoji,
    this.unicode,
    this.unicodeName,
  });
  final String? customId;
  final Json? emoji;
  final String? unicode;
  final String? unicodeName;

  @override
  State<_EmojiInfoView> createState() => _EmojiInfoViewState();
}

class _EmojiInfoViewState extends State<_EmojiInfoView> {
  Json? _fetched;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    final id = widget.customId;
    if (id != null && widget.emoji == null) {
      final store = context.read<ClientStore>();
      if (store.emojis[id] == null) {
        store.api.get('/custom/emoji/$id').then((value) {
          if (!mounted) return;
          setState(() => _fetched = (value as Map).cast<String, dynamic>());
        }).catchError((_) {
          if (mounted) setState(() => _failed = true);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final id = widget.customId;
    final emoji = widget.emoji ??
        (id == null ? null : store.emojis[id]) ??
        _fetched;
    final custom = id != null;
    final name = custom
        ? (emoji?['name'] as String?) ?? 'Unknown emoji'
        : widget.unicodeName ?? 'Unicode emoji';
    final parent = (emoji?['parent'] as Map?)?.cast<String, dynamic>();
    final parentId = parent?['id'] as String?;
    final server = parentId == null ? null : store.servers[parentId];
    final origin = !custom
        ? 'DawnChat unicode emoji pack'
        : parent?['type'] == 'Server'
        ? (server?['name'] as String?) ?? 'Unknown or unavailable server'
        : parent?['type'] == 'Detached'
        ? 'Detached emoji'
        : _failed
        ? 'Unavailable'
        : 'Loading…';

    Widget preview;
    if (custom) {
      preview = NetImage(
        '$customEmojiBaseUrl/$id',
        width: 72,
        height: 72,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, size: 48),
      );
    } else {
      preview = EmojiView(widget.unicode ?? '', size: 72);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: Gap.lg,
            children: [
              Container(
                width: 88,
                height: 88,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: br(Radius_.lg),
                ),
                child: preview,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      custom ? ':$name:' : name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      tr('From {origin}', {'origin': origin}),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    if (emoji?['animated'] == true)
                      Text(
                        tr('Animated'),
                        style: TextStyle(color: cs.primary, fontSize: 12),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Gap.lg),
          if (custom) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.tag),
              title: Text(tr('Copy emoji ID')),
              subtitle: Text(id, overflow: TextOverflow.ellipsis),
              onTap: () => copyText(context, id),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.short_text),
              title: Text(tr('Copy emoji markdown')),
              subtitle: Text(':$id:', overflow: TextOverflow.ellipsis),
              onTap: () => copyText(context, ':$id:'),
            ),
            if ((emoji?['name'] as String?) != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.emoji_emotions_outlined),
                title: Text(tr('Copy emoji name')),
                subtitle: Text(':${(emoji?['name'] as String?)}:'),
                onTap: () => copyText(
                  context,
                  ':${(emoji?['name'] as String?)}:',
                ),
              ),
          ] else ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.emoji_emotions_outlined),
              title: Text(tr('Copy emoji')),
              subtitle: Text(widget.unicode ?? ''),
              onTap: () => copyText(context, widget.unicode ?? ''),
            ),
            if (widget.unicodeName != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.short_text),
                title: Text(tr('Copy emoji name')),
                subtitle: Text(':${widget.unicodeName}:'),
                onTap: () => copyText(context, ':${widget.unicodeName}:'),
              ),
          ],
        ],
      ),
    );
  }
}

/// Informational sheet shown instead of a user profile when the author of a
/// message is a webhook, matching Android's WebHookUserSheet.
Future<void> showWebhookInfoSheet(BuildContext context) {
  final content = _WebhookInfoView();
  final sc = screenClassOf(MediaQuery.sizeOf(context));
  if (sc == ScreenClass.desktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 420),
          child: content,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(child: content),
  );
}

class _WebhookInfoView extends StatelessWidget {
  const _WebhookInfoView();

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 96,
              height: 96,
              margin: const EdgeInsets.only(bottom: Gap.lg),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: br(Radius_.lg),
              ),
              child: Icon(
                Icons.cloud_outlined,
                size: 64,
                color: cs.onPrimaryContainer,
              ),
            ),
          ),
          Text(
            tr('This message was sent by a webhook'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: Gap.md),
          Text(
            tr(
              'Webhooks are automated integrations that can post messages into a channel. They are not user accounts, so there is no user profile to open.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: Gap.xl),
          FilledButton.icon(
            onPressed: () => openUrl(
              '$supportUrl/kb/server-management/integrations-and-bots/webhooks',
            ),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text(tr('Learn more')),
          ),
        ],
      ),
    );
  }
}
