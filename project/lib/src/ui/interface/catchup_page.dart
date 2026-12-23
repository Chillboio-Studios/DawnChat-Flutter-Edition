import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';
import 'home_page.dart' show PageHeader;

/// Mobile catch-up deck for unread channels.
///
/// The upstream Android implementation is explicitly unfinished, but its core
/// interaction is defined: deal up to three unread-channel cards, swipe right
/// to mark read, swipe left to keep unread/skip, and continue through the
/// deck. This implementation keeps those semantics while replacing its
/// placeholder card body with real channel and unread metadata.
class CatchUpPage extends StatefulWidget {
  const CatchUpPage({super.key});

  @override
  State<CatchUpPage> createState() => _CatchUpPageState();
}

class _CatchUpPageState extends State<CatchUpPage> {
  final List<String> _order = [];
  final List<String> _deck = [];
  final Set<String> _previewRequested = {};
  var _cursor = 0;
  var _completed = 0;
  DismissDirection _dragDirection = DismissDirection.none;

  @override
  void initState() {
    super.initState();
    final store = context.read<ClientStore>();
    // The deck exists for triaging what needs a reply: direct conversations
    // and channels that actually pinged you. Background server chatter with
    // no mention badge stays in the sidebar, not in the deck.
    final unread = store.channels.values.where((c) {
      final id = c['_id'] as String;
      if (!store.isUnread(id)) return false;
      final type = c['channel_type'] as String?;
      if (type == 'DirectMessage' || type == 'Group') return true;
      return store.mentionCount(id) > 0;
    }).toList();
    unread.sort((a, b) {
      final aid = a['_id'] as String;
      final bid = b['_id'] as String;
      final mentions = store
          .mentionCount(bid)
          .compareTo(store.mentionCount(aid));
      if (mentions != 0) return mentions;
      final am = (a['last_message_id'] as String?) ?? aid;
      final bm = (b['last_message_id'] as String?) ?? bid;
      return bm.compareTo(am);
    });
    _order.addAll(unread.map((c) => c['_id'] as String));
    _dealCards();
  }

  void _dealCards() {
    while (_deck.length < 3 && _cursor < _order.length) {
      final channelId = _order[_cursor++];
      _deck.add(channelId);
      if (_previewRequested.add(channelId)) {
        final store = context.read<ClientStore>();
        unawaited(
          store
              .loadMessages(channelId, limit: 5)
              .then((_) {})
              .catchError((_) {}),
        );
      }
    }
  }

  void _advance({required bool markRead}) {
    if (_deck.isEmpty) return;
    final store = context.read<ClientStore>();
    final channelId = _deck.first;
    if (markRead) {
      final last = store.channels[channelId]?['last_message_id'] as String?;
      if (last != null) unawaited(store.ack(channelId, last));
    }
    setState(() {
      _deck.removeAt(0);
      _completed++;
      _dragDirection = DismissDirection.none;
      _dealCards();
    });
  }

  void _openCurrent() {
    if (_deck.isEmpty) return;
    final store = context.read<ClientStore>();
    final channelId = _deck.first;
    final serverId = store.channels[channelId]?['server'] as String?;
    context.goPath(
      serverId != null
          ? '/server/$serverId/channel/$channelId'
          : '/channel/$channelId',
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final total = _order.length;
    final tint = switch (_dragDirection) {
      DismissDirection.startToEnd => Colors.green.withValues(alpha: .16),
      DismissDirection.endToStart => cs.error.withValues(alpha: .14),
      _ => cs.primaryContainer.withValues(alpha: .08),
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      color: Color.alphaBlend(tint, cs.surfaceContainerLow),
      child: Column(
        children: [
          PageHeader(
            alwaysShowLeading: true,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: tr('Back'),
              onPressed: () => Navigator.canPop(context)
                  ? Navigator.pop(context)
                  : context.goPath('/app'),
            ),
            icon: const Icon(Icons.move_to_inbox_outlined),
            title: Text(tr('Catch up')),
            subtitle: total == 0
                ? null
                : Text(
                    tr('{done} of {total}', {
                      'done': _completed,
                      'total': total,
                    }),
                  ),
          ),
          if (total > 0)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Gap.lg,
                vertical: Gap.sm,
              ),
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : _completed / total,
                borderRadius: br(Radii.md),
              ),
            ),
          Expanded(
            child: _deck.isEmpty
                ? _CaughtUp(hasUnreadChannels: total > 0)
                : LayoutBuilder(
                    builder: (context, constraints) => Stack(
                      children: [
                        for (var depth = _deck.length - 1; depth >= 0; depth--)
                          Positioned(
                            top: 16.0 + depth * 12,
                            left: 16.0 + depth * 8,
                            right: 16.0 + depth * 8,
                            bottom: 16.0 - depth * 4,
                            child: depth == 0
                                ? Dismissible(
                                    key: ValueKey(
                                      'catchup-${_deck[depth]}-$_completed',
                                    ),
                                    direction: DismissDirection.horizontal,
                                    onUpdate: (details) {
                                      if (details.direction != _dragDirection) {
                                        setState(
                                          () => _dragDirection =
                                              details.direction,
                                        );
                                      }
                                    },
                                    background: const _SwipeBackground(
                                      markRead: true,
                                    ),
                                    secondaryBackground: const _SwipeBackground(
                                      markRead: false,
                                    ),
                                    onDismissed: (direction) => _advance(
                                      markRead:
                                          direction ==
                                          DismissDirection.startToEnd,
                                    ),
                                    child: _CatchUpCard(
                                      channelId: _deck[depth],
                                      position: _completed + 1,
                                      total: total,
                                      onOpen: _openCurrent,
                                      onKeep: () => _advance(markRead: false),
                                      onMarkRead: () =>
                                          _advance(markRead: true),
                                    ),
                                  )
                                : IgnorePointer(
                                    child: Opacity(
                                      opacity: depth == 1 ? .82 : .58,
                                      child: _CatchUpCard(
                                        channelId: _deck[depth],
                                        position: _completed + depth + 1,
                                        total: total,
                                        previewOnly: true,
                                      ),
                                    ),
                                  ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({required this.markRead});

  final bool markRead;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final color = markRead ? Colors.green : cs.error;
    return Container(
      alignment: markRead ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .24),
        borderRadius: br(Radii.xl),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Gap.sm,
        children: [
          Icon(
            markRead ? Icons.mark_email_read_outlined : Icons.inbox_outlined,
            color: color,
          ),
          Text(
            markRead ? tr('Mark as read') : tr('Keep unread'),
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _CatchUpCard extends StatelessWidget {
  const _CatchUpCard({
    required this.channelId,
    required this.position,
    required this.total,
    this.onOpen,
    this.onKeep,
    this.onMarkRead,
    this.previewOnly = false,
  });

  final String channelId;
  final int position;
  final int total;
  final VoidCallback? onOpen;
  final VoidCallback? onKeep;
  final VoidCallback? onMarkRead;
  final bool previewOnly;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final channel = store.channels[channelId];
    if (channel == null) return const SizedBox.shrink();
    final type = channel['channel_type'] as String?;
    final serverId = channel['server'] as String?;
    final server = serverId == null ? null : store.servers[serverId];
    final mentions = store.mentionCount(channelId);
    final messages = store.messages[channelId];
    final latest = messages == null || messages.isEmpty ? null : messages.last;
    final content = (latest?['content'] as String? ?? '').trim();
    final preview = content.isNotEmpty
        ? content.replaceAll(RegExp(r'\s+'), ' ')
        : (latest?['attachments'] as List?)?.isNotEmpty == true
        ? tr('Attachment')
        : tr('Unread messages are waiting in this conversation.');

    Widget leading;
    if (type == 'DirectMessage') {
      final other = ((channel['recipients'] as List?) ?? const [])
          .cast<String>()
          .firstWhere(
            (id) => id != store.userId,
            orElse: () => store.userId ?? '',
          );
      leading = UserAvatar(userId: other, size: 48, showStatus: true);
    } else if (type == 'Group') {
      leading = IconAvatar(
        url: store.api.fileUrl('icons', channel['icon'] as Map?, width: 128),
        name: store.channelName(channel),
        size: 48,
        square: false,
        forceCircle: true,
      );
    } else {
      leading = CircleAvatar(
        radius: 24,
        backgroundColor: cs.primaryContainer,
        child: Icon(
          type == 'SavedMessages' ? Icons.sticky_note_2_outlined : Icons.tag,
          color: cs.onPrimaryContainer,
        ),
      );
    }

    return Material(
      color: cs.surfaceContainerHigh,
      elevation: 6,
      borderRadius: br(Radii.xl),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: Gap.md,
              children: [
                leading,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        store.channelName(channel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        server?['name'] as String? ??
                            switch (type) {
                              'DirectMessage' => tr('Direct message'),
                              'Group' => tr('Group conversation'),
                              'SavedMessages' => tr('Saved Notes'),
                              _ => tr('Conversation'),
                            },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                UnreadDot(count: mentions),
              ],
            ),
            const Spacer(),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(Gap.lg),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: br(Radii.lg),
              ),
              child: Text(
                preview,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, color: cs.onSurface),
              ),
            ),
            const SizedBox(height: Gap.lg),
            Text(
              tr('Card {position} of {total}', {
                'position': position,
                'total': total,
              }),
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            if (!previewOnly) ...[
              const Spacer(),
              Row(
                spacing: Gap.sm,
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onKeep,
                      icon: const Icon(Icons.inbox_outlined),
                      label: Text(tr('Keep unread')),
                    ),
                  ),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: onMarkRead,
                      icon: const Icon(Icons.mark_email_read_outlined),
                      label: Text(tr('Mark read')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Gap.sm),
              SizedBox(
                width: double.infinity,
                child: TextButton.icon(
                  onPressed: onOpen,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(tr('Open conversation')),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CaughtUp extends StatelessWidget {
  const _CaughtUp({required this.hasUnreadChannels});

  final bool hasUnreadChannels;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: Gap.md,
          children: [
            Icon(Icons.move_to_inbox_outlined, size: 64, color: cs.primary),
            Text(
              hasUnreadChannels
                  ? tr('You reached the end of the deck')
                  : tr('You are all caught up'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            Text(
              hasUnreadChannels
                  ? tr('Skipped conversations remain unread.')
                  : tr('There are no unread conversations right now.'),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            FilledButton.icon(
              onPressed: () => context.goPath('/app'),
              icon: const Icon(Icons.home_outlined),
              label: Text(tr('Back to overview')),
            ),
          ],
        ),
      ),
    );
  }
}
