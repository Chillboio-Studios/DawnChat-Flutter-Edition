import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../router.dart';
import '../../theme/tokens.dart';
import '../messaging/message_tile.dart';
import '../messaging/time_utils.dart';
import '../../core/i18n.dart';

class MessageListController {
  VoidCallback? _jumpToBottom;
  void jumpToBottom() => _jumpToBottom?.call();
}

/// Drops up to [over] rows from the newest end of [list], skipping
/// pending/failed outgoing rows. Those sit at the newest end awaiting send;
/// trimming them (combined with detached-channel event dropping in the
/// store) would make a sent message vanish entirely. Fewer than [over] rows
/// are removed when unsent rows make up part of the tail.
void trimNewestEndExcludingUnsent(List<Json> list, int over) {
  var toRemove = over;
  for (var i = list.length - 1; i >= 0 && toRemove > 0; i--) {
    final m = list[i];
    if (m['pending'] == true || m['failed'] == true) continue;
    list.removeAt(i);
    toRemove--;
  }
}

sealed class _Entry {}

class _Msg extends _Entry {
  _Msg(this.message, this.tail);
  final Json message;
  final bool tail;
}

class _Divider extends _Entry {
  _Divider({this.date, this.unread = false});
  final String? date;
  final bool unread;
}

class _Blocked extends _Entry {
  _Blocked(this.count);
  final int count;
}

/// Messages in a channel with history paging, jumping and unread markers (`Messages` of the web client).
class MessageList extends StatefulWidget {
  const MessageList({
    super.key,
    required this.channel,
    this.highlightId,
    this.controller,
    this.onAtEndChanged,
  });
  final Json channel;
  final String? highlightId;
  final MessageListController? controller;
  final ValueChanged<bool>? onAtEndChanged;

  @override
  State<MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<MessageList> with WidgetsBindingObserver {
  static const _initialLimit = 30, _fetchLimit = 50, _displayLimit = 150;

  final _scroll = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  bool loading = true,
      failed = false,
      atStart = false,
      fetchingUp = false,
      fetchingDown = false;
  String? _lastReadId;
  bool _focused = true;
  bool _ackScheduled = false;
  String? _jumpedTo;
  late bool _canReadHistory;
  List<_Entry> _entries = const [];

  /// Whether the newest message row is visible in the reverse message list.
  /// Acks are deliberately tied to this instead of only to history attachment:
  /// scrolling up to read backlog must not mark live arrivals as read.
  bool _atBottom = true;

  String get id => widget.channel['_id'] as String;
  String? get serverId => widget.channel['server'] as String?;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller?._jumpToBottom = _jumpToBottom;
    _positions.itemPositions.addListener(_onPositions);
    _canReadHistory = context.read<ClientStore>().can(
      id,
      Perm.readMessageHistory,
    );
    _captureUnread();
    _initialLoad(widget.highlightId);
  }

  @override
  void didUpdateWidget(covariant MessageList old) {
    super.didUpdateWidget(old);
    widget.controller?._jumpToBottom = _jumpToBottom;
    if (old.channel['_id'] != id) {
      _lastReadId = null;
      atStart = false;
      _jumpedTo = null;
      _canReadHistory = context.read<ClientStore>().can(
        id,
        Perm.readMessageHistory,
      );
      _captureUnread();
      _initialLoad(widget.highlightId);
    } else if (widget.highlightId != null &&
        widget.highlightId != old.highlightId) {
      _jumpToMessage(widget.highlightId!);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positions.itemPositions.removeListener(_onPositions);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _focused = state == AppLifecycleState.resumed;
    if (_focused) _maybeAck();
  }

  void _captureUnread() {
    final store = context.read<ClientStore>();
    final last = store.unreads[id]?['last_id'] as String?;
    _lastReadId = store.isUnread(id) ? last : null;
  }

  bool get _atEnd => !context.read<ClientStore>().detached.contains(id);

  Future<void> _initialLoad(String? nearby, {bool refresh = false}) async {
    final store = context.read<ClientStore>();
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final existing = store.messages[id];
      final canRead = store.can(id, Perm.readMessageHistory);
      if (nearby == null &&
          !refresh &&
          existing != null &&
          existing.isNotEmpty) {
        // Conversation start is positive proof tracked by the store, never a
        // length heuristic: a small merged preview window (catch-up deck)
        // otherwise dead-ends history paging permanently.
        atStart = !canRead || store.reachedConversationStart.contains(id);
        if (canRead &&
            !atStart &&
            !store.detached.contains(id) &&
            existing.length < _initialLimit) {
          // The cached window is contiguous at the newest end but smaller
          // than a full initial page (preview merge). Top it up; the merge
          // is gapless because both ends anchor at the newest message.
          final got = await store.loadMessages(id, limit: _initialLimit);
          atStart = got.length < _initialLimit;
        }
      } else if (!canRead) {
        atStart = true;
        store.detached.remove(id);
      } else if (nearby != null) {
        await store.loadMessages(
          id,
          nearby: nearby,
          limit: _fetchLimit,
          replace: true,
        );
        atStart = false;
      } else {
        final got = await store.loadMessages(id, limit: _initialLimit);
        atStart = got.length < _initialLimit;
      }
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    _atBottom = nearby == null && _atEnd;
    setState(() => loading = false);
    widget.onAtEndChanged?.call(_atEnd);
    _maybeAck();
    if (nearby != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToMessage(nearby),
      );
    }
  }

  void _maybeAck({bool force = false}) {
    final store = context.read<ClientStore>();
    if (!_focused || !_atEnd || (!_atBottom && !force)) return;
    final last = store.channels[id]?['last_message_id'] as String?;
    if (last != null && store.isUnread(id)) store.ack(id, last);
  }

  /// Schedules an ack check after the current frame. Used when the store
  /// reports unread state (e.g. a live message arrived while viewing).
  void _scheduleAck() {
    if (_ackScheduled) return;
    _ackScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ackScheduled = false;
      if (mounted) _maybeAck();
    });
  }

  void _onPositions() {
    final pos = _positions.itemPositions.value;
    if (pos.isEmpty || loading) return;
    // In the reverse list index 0 is the newest message at the bottom. If it
    // leaves the viewport, anything arriving afterwards is below the user and
    // should surface in the unread jump callout rather than being acked.
    final atBottom = pos.any((p) => p.index == 0);
    if (atBottom != _atBottom) {
      _atBottom = atBottom;
      if (mounted) setState(() {});
      if (atBottom) _scheduleAck();
    }
    final maxIndex = pos.map((p) => p.index).reduce((a, b) => a > b ? a : b);
    final minIndex = pos.map((p) => p.index).reduce((a, b) => a < b ? a : b);
    if (maxIndex >= _entries.length - 3) _fetchUp();
    if (minIndex <= 2 && !_atEnd) _fetchDown();
  }

  Future<void> _fetchUp() async {
    final store = context.read<ClientStore>();
    final cacheTrimmed = store.messageCacheTrimmed.contains(id);
    if ((atStart && !cacheTrimmed) || fetchingUp || loading) return;
    if (!store.can(id, Perm.readMessageHistory)) return;
    final list = store.messages[id];
    if (list == null || list.isEmpty) return;
    final oldest = list.firstWhere(
      (m) => m['pending'] != true && m['failed'] != true,
      orElse: () => list.first,
    );
    fetchingUp = true;
    setState(() {});
    try {
      final got = await store.loadMessages(
        id,
        before: oldest['_id'] as String,
        limit: _fetchLimit,
      );
      if (got.length < _fetchLimit) atStart = true;
      final over = (store.messages[id]?.length ?? 0) - _displayLimit;
      if (over > 0) {
        // Trim from the newest end; we are no longer attached to the present.
        // Pending/failed outgoing rows are exempt: they sit at the newest end
        // awaiting send, and dropping them (combined with detached-channel
        // event dropping in the store) would make a sent message vanish.
        trimNewestEndExcludingUnsent(store.messages[id]!, over);
        store.detached.add(id);
        widget.onAtEndChanged?.call(false);
      }
    } catch (_) {}
    fetchingUp = false;
    if (mounted) setState(() {});
  }

  Future<void> _fetchDown() async {
    if (fetchingDown || _atEnd) return;
    final store = context.read<ClientStore>();
    if (!store.can(id, Perm.readMessageHistory)) return;
    final list = store.messages[id];
    if (list == null || list.isEmpty) return;
    fetchingDown = true;
    try {
      final got = await store.loadMessages(
        id,
        after: list.last['_id'] as String,
        limit: _fetchLimit,
      );
      if (got.length < _fetchLimit) {
        store.detached.remove(id);
        widget.onAtEndChanged?.call(true);
        _maybeAck();
      }
      final over = (store.messages[id]?.length ?? 0) - _displayLimit;
      if (over > 0) {
        store.messages[id]!.removeRange(0, over);
        atStart = false;
      }
    } catch (_) {}
    fetchingDown = false;
    if (mounted) setState(() {});
  }

  Future<void> _jumpToBottom() async {
    final store = context.read<ClientStore>();
    if (!store.can(id, Perm.readMessageHistory)) return;
    if (_atEnd) {
      _atBottom = true;
      if (_scroll.isAttached) {
        _scroll.scrollTo(index: 0, duration: const Duration(milliseconds: 250));
      }
      _maybeAck(force: true);
      if (mounted) setState(() {});
      return;
    }
    setState(() => loading = true);
    try {
      final got = await store.loadMessages(
        id,
        limit: _fetchLimit,
        replace: true,
      );
      atStart = got.length < _fetchLimit;
      store.detached.remove(id);
    } catch (_) {}
    if (!mounted) return;
    _atBottom = true;
    setState(() => loading = false);
    widget.onAtEndChanged?.call(true);
    _maybeAck(force: true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.isAttached) _scroll.jumpTo(index: 0);
    });
  }

  Future<void> _jumpToMessage(String messageId) async {
    final store = context.read<ClientStore>();
    if (!store.can(id, Perm.readMessageHistory)) return;
    if (store.messages[id]?.any((m) => m['_id'] == messageId) ?? false) {
      _scrollToMessage(messageId);
      return;
    }
    setState(() => loading = true);
    try {
      await store.loadMessages(
        id,
        nearby: messageId,
        limit: _fetchLimit,
        replace: true,
      );
      atStart = false;
    } catch (_) {}
    if (!mounted) return;
    _atBottom = false;
    setState(() => loading = false);
    widget.onAtEndChanged?.call(_atEnd);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToMessage(messageId),
    );
  }

  void _scrollToMessage(String messageId) {
    var idx = _entries.indexWhere(
      (e) => e is _Msg && e.message['_id'] == messageId,
    );
    final exact = idx >= 0;
    if (!exact) {
      // _entries is newest-first; scan oldest-first so the first ULID at or
      // after the target is the closest newer message.
      for (var i = _entries.length - 1; i >= 0; i--) {
        final e = _entries[i];
        if (e is _Msg &&
            (e.message['_id'] as String).compareTo(messageId) >= 0) {
          idx = i;
          break;
        }
      }
      // Everything loaded is older than the target, so use the newest message.
      if (idx < 0) {
        for (var i = 0; i < _entries.length; i++) {
          if (_entries[i] is _Msg) {
            idx = i;
            break;
          }
        }
      }
    }
    if (idx < 0 || !_scroll.isAttached) return;
    setState(() => _jumpedTo = exact ? messageId : null);
    _scroll.scrollTo(
      index: idx,
      alignment: .4,
      duration: const Duration(milliseconds: 300),
    );
  }

  List<_Entry> _build(ClientStore store, List<Json> list) {
    final out = <_Entry>[];
    final lastRead = _lastReadId ?? '0';
    var blocked = 0;
    var firstReadIndex = -1;
    for (var i = list.length - 1; i >= 0; i--) {
      if ((list[i]['_id'] as String).compareTo(lastRead) < 0) {
        firstReadIndex = i;
        break;
      }
    }
    void flushBlocked() {
      if (blocked > 0) {
        out.add(_Blocked(blocked));
        blocked = 0;
      }
    }

    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      final prev = i > 0 ? list[i - 1] : null;
      var tail = prev != null;
      DateTime? dateBreak;
      if (prev != null) {
        final a = _t(m), b = _t(prev);
        if (a.year != b.year || a.month != b.month || a.day != b.day) {
          dateBreak = a;
          tail = false;
        }
        if (m['author'] != prev['author'] ||
            (a.millisecondsSinceEpoch - b.millisecondsSinceEpoch).abs() >=
                420000 ||
            !_sameJson(m['masquerade'], prev['masquerade']) ||
            m['system'] != null ||
            prev['system'] != null ||
            (m['replies'] as List?)?.isNotEmpty == true ||
            ((prev['_id'] as String).compareTo(lastRead) < 0 &&
                i >= firstReadIndex)) {
          tail = false;
        }
      }
      if (dateBreak != null) {
        flushBlocked();
        out.add(_Divider(date: formatLongDate(dateBreak)));
      }
      if (store.user(m['author'] as String?)?['relationship'] == 'Blocked') {
        blocked++;
      } else {
        flushBlocked();
        out.add(_Msg(m, tail));
      }
      if (i == firstReadIndex && firstReadIndex < list.length - 1) {
        flushBlocked();
        out.add(_Divider(unread: true));
      }
    }
    flushBlocked();
    return out.reversed.toList();
  }

  static bool _sameJson(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final e in a.entries) {
        if (!b.containsKey(e.key) || !_sameJson(e.value, b[e.key])) {
          return false;
        }
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_sameJson(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  static DateTime _t(Json m) {
    try {
      return ulidTime(m['_id'] as String);
    } catch (_) {
      return DateTime.now();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = Theme.of(context).colorScheme;
    final canReadHistory = store.can(id, Perm.readMessageHistory);
    if (canReadHistory != _canReadHistory) {
      _canReadHistory = canReadHistory;
      final channelId = id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || channelId != id) return;
        if (canReadHistory) {
          _initialLoad(widget.highlightId, refresh: true);
        } else {
          setState(() {
            loading = false;
            failed = false;
            fetchingUp = false;
            fetchingDown = false;
          });
        }
      });
    }
    final list = store.messages[id] ?? const <Json>[];
    _entries = _build(store, list);

    if (loading && list.isEmpty) return const _Skeleton();
    if (failed && list.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Failed to load messages'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: () => _initialLoad(widget.highlightId),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final itemCount = _entries.length + 1; // + header
    final detached = store.detached.contains(id);
    final unreadJumpVisible = store.isUnread(id) && !_atBottom;
    final unreadMentions = store.mentionCount(id);

    // Ack live arrivals: a message event may have marked this channel unread
    // while the user is sitting at the bottom looking at it.
    if (store.isUnread(id)) _scheduleAck();

    final listView = ScrollablePositionedList.builder(
      itemScrollController: _scroll,
      itemPositionsListener: _positions,
      reverse: true,
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: itemCount,
      itemBuilder: (c, i) {
        if (i == _entries.length) {
          if (atStart && !store.messageCacheTrimmed.contains(id)) {
            return ConversationStart(channel: widget.channel);
          }
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final e = _entries[i];
        switch (e) {
          case _Msg():
            return RepaintBoundary(
              key: ValueKey(e.message['_id']),
              child: MessageTile(
                message: e.message,
                serverId: serverId,
                tail: e.tail,
                highlight:
                    e.message['_id'] == (_jumpedTo ?? widget.highlightId),
              ),
            );
          case _Divider():
            return MessageDivider(date: e.date, unread: e.unread);
          case _Blocked():
            return BlockedMessages(count: e.count);
        }
      },
    );

    return Stack(
      children: [
        Positioned.fill(child: SelectionArea(child: listView)),
        if (_lastReadId != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Padding(
              padding: const EdgeInsets.all(Gap.md),
              child: _Indicator(
                onTap: () {
                  final sid = serverId;
                  context.goPath(
                    '${sid != null ? '/server/$sid' : ''}/channel/$id/$_lastReadId',
                  );
                },
                label:
                    'New messages since ${formatRelative(_ulid(_lastReadId!), hideSuffix: false)}',
                action: tr('Jump to the beginning'),
                trailing: GestureDetector(
                  onTap: () => setState(() => _lastReadId = null),
                  child: const Icon(Icons.close, size: 16),
                ),
              ),
            ),
          ),
        if (unreadJumpVisible)
          Positioned(
            bottom: detached ? 64 : Gap.md,
            left: 0,
            right: 0,
            child: Center(
              child: _UnreadJumpCallout(
                mentions: unreadMentions,
                onTap: _jumpToBottom,
              ),
            ),
          ),
        if (detached)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Gap.md, 0, Gap.md, Gap.md),
              child: _Indicator(
                onTap: _jumpToBottom,
                label: tr('Viewing older messages'),
                action: tr('Jump to present'),
                trailing: const Icon(Icons.arrow_forward, size: 16),
              ),
            ),
          ),
        if (loading)
          Positioned.fill(
            child: ColoredBox(
              color: cs.surface.withValues(alpha: .4),
              child: const Center(child: CircularProgressIndicator()),
            ),
          ),
      ],
    );
  }

  static DateTime _ulid(String id) {
    try {
      return ulidTime(id);
    } catch (_) {
      return DateTime.now();
    }
  }
}

/// Floating pill shown when unread messages are below the visible viewport.
/// Mirrors the web client's UnreadCallout visuals: primary for ordinary
/// unreads, error-coloured when mentions are involved, and tapping scrolls to
/// the nearest unread content (the latest message in this reverse list).
class _UnreadJumpCallout extends StatelessWidget {
  const _UnreadJumpCallout({required this.mentions, required this.onTap});

  final int mentions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasMentions = mentions > 0;
    final background = hasMentions ? cs.error : cs.primary;
    final foreground = hasMentions ? cs.onError : cs.onPrimary;
    final label = hasMentions
        ? tr('{count, plural, one {# new mention} other {# new mentions}}', {
            'count': mentions,
          })
        : tr('New unreads');

    return Material(
      color: background,
      borderRadius: BorderRadius.circular(999),
      elevation: 3,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.md,
            vertical: Gap.sm,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Gap.sm,
            children: [
              Icon(Icons.expand_more, size: 16, color: foreground),
              Text(
                label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Indicator extends StatelessWidget {
  const _Indicator({
    required this.onTap,
    required this.label,
    required this.action,
    required this.trailing,
  });
  final VoidCallback onTap;
  final String label, action;
  final Widget trailing;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Color.alphaBlend(
        cs.primary.withValues(alpha: .55),
        Colors.transparent,
      ).withValues(alpha: .55),
      borderRadius: br(Radii.lg),
      child: InkWell(
        borderRadius: br(Radii.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Gap.md),
          child: DefaultTextStyle.merge(
            style: TextStyle(fontSize: 12, color: cs.onPrimary),
            child: IconTheme(
              data: IconThemeData(color: cs.onPrimary),
              child: Row(
                spacing: Gap.md,
                children: [
                  Expanded(child: Text(tr(label))),
                  Text(tr(action)),
                  trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Skeleton extends StatelessWidget {
  const _Skeleton();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = cs.surfaceContainerHighest;
    return ClipRect(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (var i = 0; i < 9; i++)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 80.0 + (i * 23 % 60),
                        height: 12,
                        decoration: BoxDecoration(
                          color: c,
                          borderRadius: br(4),
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (var j = 0; j < 1 + i % 3; j++) ...[
                        Container(
                          width: 160.0 + ((i + j) * 41 % 200),
                          height: 12,
                          decoration: BoxDecoration(
                            color: c,
                            borderRadius: br(4),
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
