import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../api/client_store.dart';
import '../core/i18n.dart';
import '../state/settings_store.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'widgets.dart';

const _maxRecentChannels = 20;
const _recentChannelsKey = 'layout.recentChannels';

/// Records a visited channel for the quick switcher's empty-query recents.
void recordQuickSwitchChannel(SettingsStore settings, String? channelId) {
  if (channelId == null || channelId.isEmpty) return;
  final current = settings.raw<List>(_recentChannelsKey) ?? const [];
  final next = <String>[
    channelId,
    for (final id in current)
      if (id is String && id != channelId) id,
  ].take(_maxRecentChannels).toList();
  settings.setRaw(_recentChannelsKey, next);
}

/// Allows the shell to close the active quick switcher for the Ctrl/Cmd+K toggle.
class QuickSwitcherController {
  VoidCallback? _close;

  void close() => _close?.call();
}

/// Opens the channel/server/user jump palette ported from the web quick switcher.
Future<void> showQuickSwitcher(
  BuildContext context, {
  QuickSwitcherController? controller,
}) {
  final store = context.read<ClientStore>();
  final settings = context.read<SettingsStore>();
  final router = GoRouter.of(context);
  final host = store.host;
  final phone = screenClassOf(MediaQuery.sizeOf(context)) == ScreenClass.phone;

  void navigate(String path) {
    final prefix = host == null ? '' : '/i/$host';
    router.go('$prefix$path');
  }

  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Close'),
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 160),
    transitionBuilder: (c, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, .025),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (dialogContext, _, _) {
      controller?._close = () {
        if (dialogContext.mounted) Navigator.of(dialogContext).pop();
      };
      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: store),
          ChangeNotifierProvider.value(value: settings),
        ],
        child: _QuickSwitcherHost(phone: phone, navigate: navigate),
      );
    },
  ).whenComplete(() {
    controller?._close = null;
  });
}

class _QuickSwitcherHost extends StatelessWidget {
  const _QuickSwitcherHost({required this.phone, required this.navigate});

  final bool phone;
  final ValueChanged<String> navigate;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final panel = _QuickSwitcherPanel(fullScreen: phone, navigate: navigate);
    if (phone) {
      return Scaffold(
        backgroundColor: cs.surfaceContainerLow,
        body: SafeArea(child: panel),
      );
    }

    final height = MediaQuery.sizeOf(context).height;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 28),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: math.max(320, height - 56),
          ),
          child: Material(
            color: cs.surfaceContainerHigh,
            elevation: 6,
            shadowColor: cs.shadow,
            borderRadius: br(Radius_.xl),
            clipBehavior: Clip.antiAlias,
            child: panel,
          ),
        ),
      ),
    );
  }
}

enum _ResultType { channel, server, user }

class _Result {
  _Result({
    required this.type,
    required this.label,
    required this.searchTerms,
    this.channel,
    this.server,
    this.user,
    this.subtitle,
    this.category,
    this.trailing,
  });

  final _ResultType type;
  final String label;
  final List<String> searchTerms;
  final Json? channel;
  final Json? server;
  final Json? user;
  final String? subtitle;
  final String? category;
  final String? trailing;
}

class _Entry {
  _Entry(this.result, this.score, this.order);

  final _Result result;
  final int score;
  final int order;
}

class _QuickSwitcherPanel extends StatefulWidget {
  const _QuickSwitcherPanel({required this.fullScreen, required this.navigate});

  final bool fullScreen;
  final ValueChanged<String> navigate;

  @override
  State<_QuickSwitcherPanel> createState() => _QuickSwitcherPanelState();
}

class _QuickSwitcherPanelState extends State<_QuickSwitcherPanel> {
  final _queryCtl = TextEditingController();
  final _searchFocus = FocusNode();
  final _itemKeys = <int, GlobalKey>{};
  String _query = '';
  int _selected = 0;
  bool _busy = false;
  String? _busyUserId;

  @override
  void dispose() {
    _queryCtl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _queryChanged(String value) {
    setState(() {
      _query = value;
      _selected = 0;
    });
  }

  GlobalKey _itemKey(int index) =>
      _itemKeys.putIfAbsent(index, () => GlobalKey());

  void _ensureVisible(int index, int delta) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _itemKeys[index]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 80),
        curve: Curves.easeOut,
        alignmentPolicy: delta < 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  void _moveSelection(int delta, int count) {
    if (count == 0) return;
    final current = math.min(_selected, count - 1);
    final next = (current + delta + count) % count;
    setState(() => _selected = next);
    _ensureVisible(next, delta);
  }

  void _close() {
    Navigator.of(context).pop();
  }

  void _closeAndGo(String path) {
    final navigate = widget.navigate;
    Navigator.of(context).pop();
    Future.microtask(() => navigate(path));
  }

  String _channelPath(Json channel) {
    final id = channel['_id'] as String;
    final server = channel['server'] as String?;
    return server == null ? '/channel/$id' : '/server/$server/channel/$id';
  }

  Json? _directChannelFor(ClientStore store, String userId) {
    for (final channel in store.channels.values) {
      if (channel['channel_type'] != 'DirectMessage') continue;
      final recipients = _stringList(channel['recipients']).toSet();
      if (recipients.contains(userId) && recipients.contains(store.userId)) {
        return channel;
      }
    }
    return null;
  }

  Future<void> _select(_Result result) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyUserId = result.type == _ResultType.user
          ? result.user!['_id'] as String?
          : null;
    });
    final store = context.read<ClientStore>();
    final settings = context.read<SettingsStore>();

    switch (result.type) {
      case _ResultType.channel:
        final channel = result.channel!;
        recordQuickSwitchChannel(settings, channel['_id'] as String);
        _closeAndGo(_channelPath(channel));
      case _ResultType.server:
        final id = result.server!['_id'] as String;
        final path = widget.fullScreen
            ? '/server/$id'
            : settings.raw<String>('layout.server.$id') ?? '/server/$id';
        _closeAndGo(path);
      case _ResultType.user:
        final userId = result.user!['_id'] as String;
        try {
          final channel =
              _directChannelFor(store, userId) ?? await store.openDm(userId);
          if (!mounted) return;
          recordQuickSwitchChannel(settings, channel['_id'] as String);
          _closeAndGo('/channel/${channel['_id']}');
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _busy = false;
            _busyUserId = null;
          });
          showSnack(context, errorText(e));
        }
    }
  }

  void _activate(List<_Result> results, int selected) {
    if (results.isEmpty) return;
    _select(results[math.min(selected, results.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final cs = context.cs;
    final results = _quickSwitchResults(store, settings, _query);
    final selected = results.isEmpty
        ? 0
        : math.min(_selected, results.length - 1);
    final empty = results.isEmpty;

    final list = ListView.builder(
      shrinkWrap: !widget.fullScreen,
      padding: const EdgeInsets.only(bottom: 8),
      itemCount: results.length,
      itemBuilder: (context, index) {
        final result = results[index];
        return _ResultRow(
          key: _itemKey(index),
          result: result,
          selected: selected == index,
          enabled: !_busy,
          busy:
              result.type == _ResultType.user &&
              result.user?['_id'] == _busyUserId,
          onHover: () {
            if (_selected == index) return;
            setState(() => _selected = index);
          },
          onTap: () => _select(result),
        );
      },
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _moveSelection(1, results.length),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _moveSelection(-1, results.length),
        const SingleActivator(LogicalKeyboardKey.enter): () =>
            _activate(results, selected),
        const SingleActivator(LogicalKeyboardKey.numpadEnter): () =>
            _activate(results, selected),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): _close,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): _close,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final available = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 640.0;
          final listHeight = math.max(
            140.0,
            math.min(360.0, available - 150.0),
          );

          return Column(
            mainAxisSize: widget.fullScreen
                ? MainAxisSize.max
                : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: _SearchBar(
                        controller: _queryCtl,
                        focusNode: _searchFocus,
                        query: _query,
                        onChanged: _queryChanged,
                        onSubmitted: () => _activate(results, selected),
                      ),
                    ),
                    if (widget.fullScreen) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: tr('Close'),
                        icon: const Icon(Icons.close),
                        onPressed: _close,
                      ),
                    ],
                  ],
                ),
              ),
              if (!empty && _query.trim().isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Text(
                    tr('PREVIOUS CHANNELS'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .6,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (empty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                  child: Text(
                    _query.trim().isEmpty
                        ? tr('No recent channels')
                        : tr('No results'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
                  ),
                )
              else if (widget.fullScreen)
                Expanded(child: list)
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: listHeight),
                  child: list,
                ),
              const Divider(height: 1),
              const _Protip(),
            ],
          );
        },
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Container(
      height: 56,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: br(Radius_.xxl),
      ),
      child: Row(
        children: [
          const SizedBox(width: 16),
          Icon(Icons.search, size: 20, color: cs.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.go,
              onChanged: onChanged,
              onSubmitted: (_) => onSubmitted(),
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(
                border: InputBorder.none,
                isCollapsed: true,
                hintText: tr('Where would you like to go?'),
                hintStyle: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          ),
          if (query.isNotEmpty)
            IconButton(
              tooltip: tr('Clear'),
              icon: const Icon(Icons.close, size: 20),
              onPressed: () {
                controller.clear();
                onChanged('');
                focusNode.requestFocus();
              },
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({
    super.key,
    required this.result,
    required this.selected,
    required this.enabled,
    required this.busy,
    required this.onHover,
    required this.onTap,
  });

  final _Result result;
  final bool selected;
  final bool enabled;
  final bool busy;
  final VoidCallback onHover;
  final VoidCallback onTap;

  String _semanticsLabel() {
    if (result.type == _ResultType.server) {
      return tr('Server: {name}', {'name': result.label});
    }
    if (result.type == _ResultType.user) {
      return tr('User: {name}', {'name': result.label});
    }
    final parts = [result.label];
    if (result.category != null) {
      parts.add(tr('in category {category}', {'category': result.category}));
    }
    if (result.trailing != null) {
      parts.add(tr('in server {server}', {'server': result.trailing}));
    }
    return parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final subtle = cs.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: _semanticsLabel(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Material(
          color: selected ? cs.surfaceContainerHighest : Colors.transparent,
          borderRadius: br(Radius_.md),
          child: MouseRegion(
            onEnter: (_) => onHover(),
            child: InkWell(
              borderRadius: br(Radius_.md),
              onTap: enabled ? onTap : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: Center(child: _leading(context)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: result.label,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (result.subtitle != null)
                              TextSpan(
                                text: '  ${result.subtitle}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w400,
                                  color: subtle,
                                ),
                              ),
                            if (result.category != null)
                              TextSpan(
                                text: '  ${result.category}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w400,
                                  color: subtle.withValues(alpha: .75),
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (busy) ...[
                      const SizedBox(width: 10),
                      const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ] else if (result.trailing != null) ...[
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 112),
                        child: Text(
                          result.trailing!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: TextStyle(fontSize: 12, color: subtle),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _leading(BuildContext context) {
    final store = context.read<ClientStore>();
    final cs = context.cs;
    switch (result.type) {
      case _ResultType.server:
        final server = result.server!;
        return IconAvatar(
          url: store.api.fileUrl('icons', server['icon'] as Map?, width: 96),
          name: result.label,
          size: 28,
          square: false,
        );
      case _ResultType.user:
        return UserAvatar(
          userId: result.user!['_id'] as String?,
          size: 28,
          showStatus: true,
        );
      case _ResultType.channel:
        final channel = result.channel!;
        final type = channel['channel_type'] as String?;
        if (type == 'DirectMessage') {
          return UserAvatar(userId: _dmRecipient(store, channel), size: 28);
        }
        if (type == 'Group') {
          return IconAvatar(
            url: store.api.fileUrl('icons', channel['icon'] as Map?, width: 96),
            name: result.label,
            size: 28,
            square: false,
          );
        }
        if (type == 'SavedMessages') {
          return Icon(
            Icons.sticky_note_2_outlined,
            size: 24,
            color: cs.onSurfaceVariant,
          );
        }
        return Icon(
          _voiceChannel(channel) ? Icons.headset_mic : Icons.grid_3x3,
          size: 24,
          color: cs.onSurfaceVariant,
        );
    }
  }
}

class _Protip extends StatelessWidget {
  const _Protip();

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    Widget key(String text) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: br(Radius_.sm),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          color: cs.onSurface,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('Pro tip:'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: cs.primary,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  tr('Start searches with'),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                key('@'),
                key('#'),
                key('!'),
                key('*'),
                Text(
                  tr('to narrow results.'),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

({String? filter, String query}) _parseQuery(String input) {
  final raw = input.trimLeft();
  String? filter;
  for (final candidate in const ['@', '#', '!', '*']) {
    if (raw.startsWith(candidate)) {
      filter = candidate;
      break;
    }
  }
  final query = (filter == null ? raw : raw.substring(1)).trim().toLowerCase();
  return (filter: filter, query: query);
}

List<_Result> _quickSwitchResults(
  ClientStore store,
  SettingsStore settings,
  String input,
) {
  final parsed = _parseQuery(input);
  final filter = parsed.filter;
  final query = parsed.query;

  if (filter == null && query.isEmpty) {
    final out = <_Result>[];
    final recent = settings.raw<List>(_recentChannelsKey) ?? const [];
    for (final id in recent) {
      if (id is! String) continue;
      final channel = store.channels[id];
      if (channel != null) out.add(_channelResult(store, channel));
      if (out.length >= _maxRecentChannels) break;
    }
    return out;
  }

  final channels = <_Entry>[];
  var channelOrder = 0;
  for (final channel in store.channels.values) {
    final result = _channelResult(store, channel);
    final score = _bestScore(query, result.searchTerms);
    if (score != null) {
      channels.add(_Entry(result, score, channelOrder));
    }
    channelOrder++;
  }

  final servers = <_Entry>[];
  var serverOrder = 0;
  for (final server in store.serverList) {
    final result = _serverResult(server);
    final score = _bestScore(query, result.searchTerms);
    if (score != null) servers.add(_Entry(result, score, serverOrder));
    serverOrder++;
  }

  final dmUsers = <String>{
    for (final channel in store.channels.values)
      if (channel['channel_type'] == 'DirectMessage')
        ?_dmRecipient(store, channel),
  };
  final users = <_Entry>[];
  var userOrder = 0;
  for (final user in store.users.values) {
    final id = user['_id'] as String?;
    final relationship = user['relationship'] as String?;
    final include =
        id != null &&
        id != store.userId &&
        !dmUsers.contains(id) &&
        !store.isDeletedUser(user) &&
        relationship != 'Blocked' &&
        relationship != 'BlockedOther';
    if (include) {
      final result = _userResult(store, user);
      final score = _bestScore(query, result.searchTerms);
      if (score != null) users.add(_Entry(result, score, userOrder));
    }
    userOrder++;
  }

  int typeRank(_Entry entry) {
    switch (entry.result.type) {
      case _ResultType.channel:
        return _conversation(entry.result.channel!) ? 2 : 0;
      case _ResultType.server:
        return 1;
      case _ResultType.user:
        return 3;
    }
  }

  int compare(_Entry a, _Entry b) {
    final score = a.score.compareTo(b.score);
    if (score != 0) return score;
    final type = typeRank(a).compareTo(typeRank(b));
    return type != 0 ? type : a.order.compareTo(b.order);
  }

  List<_Entry> sorted(Iterable<_Entry> entries) =>
      entries.toList()..sort(compare);
  List<_Result> finish(Iterable<_Entry> entries) => [
    for (final entry in sorted(entries).take(_maxRecentChannels)) entry.result,
  ];

  if (filter == '*') return finish(servers);
  if (filter == '#') {
    return finish(
      channels.where((e) => e.result.channel?['channel_type'] == 'TextChannel'),
    );
  }
  if (filter == '!') {
    return finish(
      channels.where((e) {
        final channel = e.result.channel!;
        return channel['server'] != null && _voiceChannel(channel);
      }),
    );
  }
  if (filter == '@') {
    final conversations = channels.where((e) {
      final type = e.result.channel?['channel_type'];
      return type == 'DirectMessage' || type == 'Group';
    });
    return finish([...conversations, ...users]);
  }

  return finish([...channels, ...servers, ...users]);
}

_Result _serverResult(Json server) {
  final name = server['name'] as String? ?? tr('Unnamed');
  return _Result(
    type: _ResultType.server,
    label: name,
    server: server,
    searchTerms: [name],
  );
}

_Result _userResult(ClientStore store, Json user) {
  final id = user['_id'] as String?;
  final label = store.displayName(id);
  final username = user['username'] as String?;
  final tag = store.userTag(user);
  return _Result(
    type: _ResultType.user,
    label: label,
    subtitle: tag,
    user: user,
    searchTerms: {label, ?username, tag}.toList(),
  );
}

_Result _channelResult(ClientStore store, Json channel) {
  final label = _channelLabel(store, channel);
  final username = _dmUsername(store, channel, label);
  final category = _channelCategory(store, channel);
  final serverId = channel['server'] as String?;
  final serverName = serverId == null
      ? null
      : store.servers[serverId]?['name'] as String?;
  final tag = _dmTag(store, channel);
  return _Result(
    type: _ResultType.channel,
    label: label,
    subtitle: username,
    category: category,
    trailing: serverName,
    channel: channel,
    searchTerms: {label, ?username, ?tag}.toList(),
  );
}

String _channelLabel(ClientStore store, Json channel) {
  switch (channel['channel_type']) {
    case 'SavedMessages':
      return tr('Saved Notes');
    case 'DirectMessage':
      final recipient = _dmRecipient(store, channel);
      return recipient == null
          ? tr('Unknown User')
          : store.displayName(recipient);
    default:
      return channel['name'] as String? ?? tr('Unnamed');
  }
}

String? _dmRecipient(ClientStore store, Json channel) {
  final recipients = _stringList(channel['recipients']);
  for (final id in recipients) {
    if (id != store.userId) return id;
  }
  return recipients.isEmpty ? null : recipients.first;
}

String? _dmUsername(ClientStore store, Json channel, String label) {
  if (channel['channel_type'] != 'DirectMessage') return null;
  final user = store.user(_dmRecipient(store, channel));
  if (user == null || store.isDeletedUser(user)) return null;
  final username = user['username'] as String?;
  return username == null || username == label ? null : username;
}

String? _dmTag(ClientStore store, Json channel) {
  if (channel['channel_type'] != 'DirectMessage') return null;
  final user = store.user(_dmRecipient(store, channel));
  if (user == null || store.isDeletedUser(user)) return null;
  return store.userTag(user);
}

String? _channelCategory(ClientStore store, Json channel) {
  if (channel['channel_type'] != 'TextChannel') return null;
  final server = store.servers[channel['server']];
  final id = channel['_id'];
  for (final raw in (server?['categories'] as List?) ?? const []) {
    if (raw is! Map) continue;
    final channels = _stringList(raw['channels']);
    if (channels.contains(id)) return raw['title'] as String?;
  }
  return null;
}

List<String> _stringList(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is String) item,
];

bool _conversation(Json channel) {
  final type = channel['channel_type'];
  return type == 'DirectMessage' || type == 'Group' || type == 'SavedMessages';
}

bool _voiceChannel(Json channel) =>
    channel['voice'] != null || channel['channel_type'] == 'VoiceChannel';

String _normalize(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

int? _bestScore(String query, Iterable<String> terms) {
  int? best;
  for (final term in terms) {
    final score = _fuzzyScore(query, term);
    if (score != null && (best == null || score < best)) best = score;
  }
  return best;
}

int? _fuzzyScore(String query, String text) {
  final q = _normalize(query);
  final t = _normalize(text);
  if (q.isEmpty) return 0;
  if (t.isEmpty) return null;
  if (t == q) return 0;
  if (t.startsWith(q)) return 1;

  final index = t.indexOf(q);
  if (index >= 0) {
    final boundary = index > 0 && RegExp(r'[\s\-_]').hasMatch(t[index - 1]);
    return (boundary ? 4 : 12) + index;
  }

  final qRunes = q.runes.toList();
  final tRunes = t.runes.toList();
  var position = 0;
  var first = -1;
  var gaps = 0;
  for (final rune in qRunes) {
    var found = -1;
    for (var i = position; i < tRunes.length; i++) {
      if (tRunes[i] == rune) {
        found = i;
        break;
      }
    }
    if (found < 0) return null;
    if (first < 0) first = found;
    if (position > 0) gaps += found - position;
    position = found + 1;
  }
  final lengthPenalty = (tRunes.length - qRunes.length).clamp(0, 50).toInt();
  return 100 + first * 3 + gaps * 2 + lengthPenalty;
}
