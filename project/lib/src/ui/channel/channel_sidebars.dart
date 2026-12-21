import 'package:material_ui/material_ui.dart';

import '../net_image.dart';

import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../core/timeout_tracker.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../menus/context_menu.dart';
import '../menus/user_menu.dart';
import '../messaging/message_tile.dart';
import '../profile/hover_user_card.dart';
import '../../router.dart';
import '../widgets.dart';
import '../../core/i18n.dart';

String userStatusText(ClientStore store, String userId) {
  final u = store.user(userId);
  final text = (u?['status'] as Map?)?['text'] as String?;
  if (text != null && text.isNotEmpty) return text;
  if (u?['online'] != true) return 'Offline';
  return switch ((u?['status'] as Map?)?['presence']) {
    'Busy' => 'Busy',
    'Focus' => 'Focus',
    'Idle' => 'Idle',
    'Invisible' => 'Offline',
    _ => 'Online',
  };
}

/// Right sidebar listing a server's or group's members.
class MemberSidebar extends StatefulWidget {
  const MemberSidebar({
    super.key,
    required this.channel,
    this.width = Layout.channelSidebarWidth,
  });
  final Json channel;
  final double width;

  @override
  State<MemberSidebar> createState() => _MemberSidebarState();
}

class _MemberSidebarState extends State<MemberSidebar> {
  bool _loading = false;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  @override
  void didUpdateWidget(MemberSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel['server'] != widget.channel['server']) {
      _loadMembers();
    }
  }

  Future<void> _loadMembers() async {
    final request = ++_request;
    final serverId = widget.channel['server'] as String?;
    _loading = serverId != null;
    _failed = false;
    if (serverId == null) return;
    try {
      await context.read<ClientStore>().loadMembers(serverId);
    } catch (_) {
      if (mounted && request == _request) _failed = true;
    }
    if (mounted && request == _request) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final serverId = channel['server'] as String?;
    final isGroup = channel['channel_type'] == 'Group';

    final items = <_MemberSidebarItem>[];
    if (_loading) items.add(const _LoadingItem());
    if (_failed) items.add(const _RetryItem());

    if (isGroup) {
      final recipients =
          ((channel['recipients'] as List?) ?? const []).cast<String>();
      final sorted = <(String, String)>[
        for (final id in recipients) (id, store.displayName(id).toLowerCase()),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
      items.add(_TitleItem('${sorted.length} members'));
      for (final (u, _) in sorted) {
        items.add(_GroupMemberItem(u));
      }
    } else if (serverId != null) {
      final server = store.servers[serverId] ?? const {};
      final roles =
          (server['roles'] as Map?)?.cast<String, dynamic>() ?? const {};
      final hoisted =
          roles.entries.where((e) => e.value['hoist'] == true).toList()..sort(
            (a, b) => ((a.value['rank'] as num?) ?? 0).compareTo(
              (b.value['rank'] as num?) ?? 0,
            ),
          );
      final byRole = <String, List<(String, String)>>{
        'default': [],
        'offline': [],
        for (final h in hoisted) h.key: [],
      };
      final restricted =
          ((channel['default_permissions'] != null) ||
          ((channel['role_permissions'] as Map?)?.isNotEmpty ?? false));
      final members = store.members[serverId] ?? const {};
      for (final entry in members.entries) {
        final userId = entry.key;
        final m = entry.value;
        if (restricted) {
          final p = channelPermissions(
            channel: channel,
            server: server,
            member: m,
            userId: userId,
          );
          if (!p.contains(Perm.viewChannel)) continue;
        }
        final sortName =
            ((m['nickname'] as String?) ?? store.displayName(userId))
                .toLowerCase();
        if (store.user(userId)?['online'] != true) {
          byRole['offline']!.add((userId, sortName));
          continue;
        }
        final mine = ((m['roles'] as List?) ?? const []).cast<String>();
        String? bucket;
        for (final h in hoisted) {
          if (mine.contains(h.key)) {
            bucket = h.key;
            break;
          }
        }
        byRole[bucket ?? 'default']!.add((userId, sortName));
      }
      final sections = <(String, String, String?)>[
        for (final h in hoisted)
          (
            h.key,
            h.value['name'] as String? ?? '',
            h.value['icon'] != null
                ? store.api.fileUrl('icons', h.value['icon'] as Map?, width: 32)
                : null,
          ),
        ('default', 'Online', null),
        ('offline', 'Offline', null),
      ];
      var online = 0;
      for (final s in sections) {
        if (s.$1 != 'offline') online += byRole[s.$1]!.length;
      }
      final large = ((server['approximate_member_count'] as num?) ?? 0) > 1000;
      if (!large) {
        items.add(_TitleItem('$online members online', onlineDot: true));
      }
      final channelId = channel['_id'] as String;
      for (final s in sections) {
        final list = byRole[s.$1]!..sort((a, b) => a.$2.compareTo(b.$2));
        if (list.isEmpty) continue;
        items.add(_RoleHeaderItem(s.$2, list.length, s.$3));
        for (final (userId, _) in list) {
          items.add(_ServerMemberItem(userId, serverId, channelId));
        }
      }
    }

    return SizedBox(
      width: widget.width,
      child: Padding(
        padding: const EdgeInsets.only(right: Gap.md),
        child: ListView.builder(
          itemCount: items.length,
          itemBuilder: (context, index) => switch (items[index]) {
            _LoadingItem() => const LinearProgressIndicator(),
            _RetryItem() => TextButton.icon(
              onPressed: () {
                setState(() {});
                _loadMembers();
              },
              icon: const Icon(Icons.refresh),
              label: Text(tr('Try again')),
            ),
            _TitleItem(:final text, :final onlineDot) => Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 0, 0),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
                child: Row(
                  spacing: 6,
                  children: [
                    if (onlineDot) const _Dot(),
                    Text(text),
                  ],
                ),
              ),
            ),
            _RoleHeaderItem(:final name, :final count, :final iconUrl) =>
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 28, 0, 0),
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                  child: Row(
                    spacing: 6,
                    children: [
                      if (iconUrl != null)
                        ClipRRect(
                          borderRadius: br(Radii.sm),
                          child: NetImage(
                            iconUrl,
                            width: 16,
                            height: 16,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                const SizedBox(width: 16, height: 16),
                          ),
                        ),
                      Text(name),
                      Text(' – $count'),
                    ],
                  ),
                ),
              ),
            _GroupMemberItem(:final userId) => RepaintBoundary(
              child: MemberRow(
                key: ValueKey(userId),
                userId: userId,
                group: channel,
              ),
            ),
            _ServerMemberItem(:final userId, :final serverId, :final channelId) =>
              RepaintBoundary(
                child: MemberRow(
                  key: ValueKey(userId),
                  userId: userId,
                  serverId: serverId,
                  channelId: channelId,
                ),
              ),
          },
        ),
      ),
    );
  }
}

sealed class _MemberSidebarItem {
  const _MemberSidebarItem();
}

final class _LoadingItem extends _MemberSidebarItem {
  const _LoadingItem();
}

final class _RetryItem extends _MemberSidebarItem {
  const _RetryItem();
}

final class _TitleItem extends _MemberSidebarItem {
  const _TitleItem(this.text, {this.onlineDot = false});
  final String text;
  final bool onlineDot;
}

final class _RoleHeaderItem extends _MemberSidebarItem {
  const _RoleHeaderItem(this.name, this.count, this.iconUrl);
  final String name;
  final int count;
  final String? iconUrl;
}

final class _GroupMemberItem extends _MemberSidebarItem {
  const _GroupMemberItem(this.userId);
  final String userId;
}

final class _ServerMemberItem extends _MemberSidebarItem {
  const _ServerMemberItem(this.userId, this.serverId, this.channelId);
  final String userId;
  final String serverId;
  final String channelId;
}

/// Phone/tablet presentation of the member list, matching Android's
/// MemberListSheet: tapping opens the user card and long-pressing a row keeps
/// the existing member context actions.
Future<void> showMemberListSheet(BuildContext context, Json channel) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .78,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.md),
              child: Text(
                tr('Members'),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            Expanded(
              child: MemberSidebar(
                channel: channel,
                width: double.infinity,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot();
  @override
  Widget build(BuildContext context) => Container(
    width: 8,
    height: 8,
    decoration: BoxDecoration(
      color: StatusColors.of('Online'),
      shape: BoxShape.circle,
    ),
  );
}

class MemberRow extends StatefulWidget {
  const MemberRow({
    super.key,
    required this.userId,
    this.serverId,
    this.group,
    this.channelId,
  });
  final String userId;
  final String? serverId, channelId;
  final Json? group;

  @override
  State<MemberRow> createState() => _MemberRowState();
}

class _MemberRowState extends State<MemberRow> {
  late final _timeoutTracker = TimeoutTracker(() {
    if (mounted) setState(() {});
  });

  @override
  void dispose() {
    _timeoutTracker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final userId = widget.userId;
    final serverId = widget.serverId;
    final online = store.user(userId)?['online'] == true;
    final member = serverId == null ? null : store.members[serverId]?[userId];
    final timeout = member?['timeout'] as String?;
    final timedOut = _timeoutTracker.isActive(timeout);
    final canModerate =
        serverId != null && store.canInServer(serverId, Perm.timeoutMembers);
    final status = userStatusText(store, userId);
    final colour = store.roleColour(userId, serverId);
    final name = store.displayName(userId, server: serverId);
    void card() => openUserCard(context, userId, serverId: serverId);

    return GestureDetector(
      onSecondaryTapUp: (d) => showContextMenu(
        context,
        d.globalPosition,
        userMenu(context, userId, serverId: serverId),
      ),
      onLongPressStart: (d) => showContextMenu(
        context,
        d.globalPosition,
        userMenu(context, userId, serverId: serverId),
      ),
      child: HoverUserCard(
        userId: userId,
        serverId: serverId,
        child: MenuButton(
          height: 42,
          muted: !online,
          active: online,
          onTap: card,
          leading: Opacity(
            opacity: timedOut && canModerate ? .5 : 1,
            child: UserAvatar(userId: userId, size: 32, showStatus: true),
          ),
          title: Row(
            spacing: 4,
            children: [
              Flexible(
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, color: colour),
                ),
              ),
              if (timedOut && canModerate)
                Tooltip(
                  message:
                      'Timed out until ${DateTime.parse(timeout!).toLocal()}',
                  child: Icon(Icons.timer_off, size: 14, color: cs.outline),
                ),
            ],
          ),
          subtitle: Tooltip(
            message: status,
            child: Text(status, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
    );
  }
}

/// Search results / pinned messages sidebar.
class SearchSidebar extends StatefulWidget {
  const SearchSidebar({
    super.key,
    required this.channel,
    this.query,
    this.pinned = false,
  });
  final Json channel;
  final String? query;
  final bool pinned;
  @override
  State<SearchSidebar> createState() => _SearchSidebarState();
}

class _SearchSidebarState extends State<SearchSidebar> {
  String sort = 'Latest';
  Future<List<Json>>? _future;
  String _key = '';

  @override
  Widget build(BuildContext context) {
    final store = context.read<ClientStore>();
    final cs = context.cs;
    final id = widget.channel['_id'] as String;
    final key = '$id|${widget.query}|${widget.pinned}|$sort';
    if (key != _key) {
      _key = key;
      _future = store.searchMessages(
        id,
        query: widget.query,
        pinned: widget.pinned,
        sort: widget.pinned ? 'Latest' : sort,
      );
    }
    final sid = widget.channel['server'] as String?;
    return Column(
      children: [
        if (!widget.pinned)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.md),
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'Relevance', label: Text(tr('Relevance'))),
                ButtonSegment(value: 'Latest', label: Text(tr('Latest'))),
                ButtonSegment(value: 'Oldest', label: Text(tr('Oldest'))),
              ],
              selected: {sort},
              onSelectionChanged: (s) => setState(() => sort = s.first),
            ),
          ),
        Expanded(
          child: FutureBuilder<List<Json>>(
            future: _future,
            builder: (c, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snap.hasError) {
                return Center(
                  child: Text(
                    errorText(snap.error!),
                    style: TextStyle(color: cs.error),
                  ),
                );
              }
              final msgs = snap.data ?? const [];
              if (msgs.isEmpty) {
                return Center(
                  child: Text(
                    widget.pinned ? 'No pinned messages' : 'No results',
                    style: TextStyle(color: cs.outline),
                  ),
                );
              }
              return ListView(
                children: [
                  for (final m in msgs)
                    MessageTile(
                      key: ValueKey(m['_id']),
                      message: m,
                      serverId: sid,
                      isLink: MessageLink.link,
                      onTapLink: () => context.goPath(
                        '${sid != null ? '/server/$sid' : ''}/channel/$id/${m['_id']}',
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
