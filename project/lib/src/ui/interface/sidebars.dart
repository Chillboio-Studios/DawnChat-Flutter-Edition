import 'package:material_ui/material_ui.dart';

import '../net_image.dart';

import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/notification_settings.dart';
import '../../api/permissions.dart';
import '../../router.dart';
import '../../state/channel_ordering.dart';
import '../../state/draft_store.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../settings/server_settings.dart';
import '../modals/server_modals.dart';
import '../modals/view_as_role_modal.dart';
import '../voice/voice_ui.dart';
import '../widgets.dart';
import '../../voice/voice_manager.dart';
import '../../voice/voice_utils.dart';
import '../menus/context_menu.dart';
import '../menus/server_menus.dart' as menus;
import 'interface_shell.dart';
import 'view_as_banner.dart';
import '../../core/i18n.dart';

class SidebarPanel extends StatelessWidget {
  const SidebarPanel({super.key, required this.target});
  final NavTarget target;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Container(
      color: cs.surfaceContainerHigh,
      child: target.serverId != null
          ? ServerSidebar(
              serverId: target.serverId!,
              channelId: target.channelId,
            )
          : HomeSidebar(channelId: target.channelId),
    );
  }
}

Future<void> showNotificationOptions(
  BuildContext context,
  String kind,
  String id,
) {
  final store = context.read<ClientStore>();
  return showDialog<void>(
    context: context,
    builder: (c) => AnimatedBuilder(
      animation: store,
      builder: (c, _) {
        final level = store.notificationPreferenceFor(kind, id);
        final muted = store.isNotificationMuted(kind, id);

        Widget mute(String label, Duration? d) => ListTile(
          dense: true,
          title: Text(tr(label)),
          onTap: () {
            if (d == null) {
              store.setNotificationPreference(
                kind,
                id,
                NotificationSetting.none,
              );
            } else {
              store.setNotificationMuteUntil(kind, id, DateTime.now().add(d));
            }
          },
        );

        return AlertDialog(
          title: const Text('Notification options'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RadioGroup<String?>(
                  groupValue: level,
                  onChanged: (v) {
                    store.setNotificationPreference(
                      kind,
                      id,
                      v ?? NotificationSetting.mentions,
                    );
                  },
                  child: Column(
                    children: [
                      RadioListTile<String?>(
                        title: Text(tr('Default')),
                        value: null,
                      ),
                      RadioListTile<String?>(
                        title: Text(tr('All Messages')),
                        value: NotificationSetting.allMessages,
                      ),
                      RadioListTile<String?>(
                        title: Text(tr('Mentions Only')),
                        value: NotificationSetting.mentions,
                      ),
                      RadioListTile<String?>(
                        title: Text(tr('None')),
                        value: NotificationSetting.none,
                      ),
                    ],
                  ),
                ),
                const Divider(),
                if (muted)
                  ListTile(
                    dense: true,
                    title: Text(tr('Unmute')),
                    leading: const Icon(Icons.notifications_active_outlined),
                    onTap: () {
                      store.clearNotificationMute(kind, id);
                    },
                  )
                else ...[
                  mute('Mute for 15 minutes', const Duration(minutes: 15)),
                  mute('Mute for 1 hour', const Duration(hours: 1)),
                  mute('Mute for 3 hours', const Duration(hours: 3)),
                  mute('Mute for 8 hours', const Duration(hours: 8)),
                  mute('Mute for 24 hours', const Duration(hours: 24)),
                  mute('Mute until I turn it back on', null),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('Done')),
            ),
          ],
        );
      },
    ),
  );
}

class _Category extends StatelessWidget {
  const _Category(this.title, {this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Gap.lg, Gap.xl - 5, Gap.lg, Gap.md),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.cs.onSurfaceVariant,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class HomeSidebar extends StatelessWidget {
  const HomeSidebar({super.key, this.channelId});
  final String? channelId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final drafts = context.watch<DraftStore>();
    final path = relPath(GoRouterState.of(context).uri.path);
    final pending = store.incomingRequests.length;
    final draftCount = drafts.draftChannels.length;
    final saved = store.channels.values
        .where((c) => c['channel_type'] == 'SavedMessages')
        .firstOrNull;

    return ListView(
      padding: const EdgeInsets.only(bottom: 8),
      children: [
        Container(
          height: 48,
          margin: const EdgeInsets.all(Gap.md).copyWith(left: Gap.lg),
          alignment: Alignment.centerLeft,
          child: Text(
            tr('Conversations'),
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
        ),
        MenuButton(
          leading: const Icon(Icons.home_outlined),
          title: Text(tr('Home')),
          selected: path == '/app' || path == '/',
          onTap: () => context.goPath('/app'),
        ),
        const SizedBox(height: 5),
        MenuButton(
          leading: const Icon(Icons.group_outlined),
          title: Text(tr('Friends')),
          selected: path == '/friends',
          trailing: pending > 0
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Gap.md,
                    vertical: Gap.sm,
                  ),
                  decoration: BoxDecoration(
                    color: context.cs.error,
                    borderRadius: br(Radii.md),
                  ),
                  child: Text(
                    '$pending requests',
                    style: TextStyle(
                      color: context.cs.onError,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : null,
          onTap: () => context.goPath('/friends'),
        ),
        const SizedBox(height: 5),
        MenuButton(
          leading: const Icon(Icons.sticky_note_2_outlined),
          title: Text(tr('Saved Notes')),
          selected: saved != null && saved['_id'] == channelId,
          onTap: () async {
            if (saved != null) {
              context.goPath('/channel/${saved['_id']}');
            } else {
              final c = await store.openDm(store.userId!);
              if (context.mounted) context.goPath('/channel/${c['_id']}');
            }
          },
        ),
        const SizedBox(height: 5),
        MenuButton(
          leading: const Icon(Icons.drafts_outlined),
          title: Text(tr('Drafts')),
          selected: path == '/drafts',
          trailing: draftCount > 0
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Gap.md,
                    vertical: Gap.sm,
                  ),
                  decoration: BoxDecoration(
                    color: context.cs.surfaceContainerHighest,
                    borderRadius: br(Radii.md),
                  ),
                  child: Text(
                    '$draftCount',
                    style: TextStyle(
                      color: context.cs.onSurfaceVariant,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              : null,
          onTap: () => context.goPath('/drafts'),
        ),
        _Category(
          'Direct Messages',
          trailing: InkWell(
            onTap: () => _createGroup(context),
            child: const Icon(Icons.add, size: 20),
          ),
        ),
        for (final c in store.dmList)
          _DmEntry(channel: c, active: c['_id'] == channelId),
      ],
    );
  }

  Future<void> _createGroup(BuildContext context) async {
    final store = context.read<ClientStore>();
    final name = await promptText(
      context,
      'Create a group',
      label: tr('Group Name'),
      action: tr('Create'),
    );
    if (name == null || name.isEmpty) return;
    try {
      final c = ((await store.api.post('/channels/create', {
        'name': name,
        'users': <String>[],
      })) as Map).cast<String, dynamic>();
      store.channels[c['_id']] = c;
      if (context.mounted) context.goPath('/channel/${c['_id']}');
    } catch (e) {
      if (context.mounted) showSnack(context, errorText(e));
    }
  }
}

class _DmEntry extends StatelessWidget {
  const _DmEntry({required this.channel, required this.active});
  final Map<String, dynamic> channel;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final id = channel['_id'] as String;
    final isGroup = channel['channel_type'] == 'Group';
    final other = (channel['recipients'] as List?)?.cast<String>().firstWhere(
      (r) => r != store.userId,
      orElse: () => '',
    );
    final unread = store.isUnread(id);
    final u = store.user(other);
    final status =
        (u?['status'] as Map?)?['text'] as String? ??
        (u?['online'] == true
            ? ((u?['status'] as Map?)?['presence'] ?? 'Online') as String
            : 'Offline');
    return ContextMenuRegion(
      builder: (ctx) => menus.channelMenu(ctx, channel),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: MenuButton(
          height: 48,
          selected: active,
          active: unread,
          leading: isGroup
              ? IconAvatar(
                  url: store.api.fileUrl(
                    'icons',
                    channel['icon'] as Map?,
                    width: 64,
                  ),
                  name: store.channelName(channel),
                )
              : UserAvatar(userId: other, size: 32, showStatus: true),
          title: Text(store.channelName(channel)),
          subtitle: Text(
            isGroup
                ? '${(channel['recipients'] as List).length} Members'
                : status,
          ),
          trailing: unread && !active
              ? UnreadDot(count: store.mentionCount(id))
              : null,
          onTap: () => context.goPath('/channel/$id'),
        ),
      ),
    );
  }
}

class ServerSidebar extends StatelessWidget {
  const ServerSidebar({super.key, required this.serverId, this.channelId});
  final String serverId;
  final String? channelId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final voice = context.watch<VoiceManager>();
    final cs = context.cs;
    final server = store.servers[serverId];
    if (server == null) return const SizedBox.shrink();

    final all = store.channelsOfServer(serverId);
    final categories = orderedCategories(
      (server['categories'] as List?)?.cast<dynamic>(),
      [for (final c in all) c['_id'] as String],
    );
    final banner = store.api.fileUrl(
      'banners',
      server['banner'] as Map?,
      width: 480,
    );
    final phone =
        screenClassOf(MediaQuery.sizeOf(context)) == ScreenClass.phone;
    final collapseKey = 'layout.collapsedCats.$serverId';
    final collapsed = (settings.raw<List>(collapseKey) ?? const [])
        .whereType<String>()
        .toSet();

    void toggleCategory(String id) {
      final list = [...collapsed];
      if (list.contains(id)) {
        list.remove(id);
      } else {
        list.add(id);
      }
      settings.setRaw(collapseKey, list);
    }

    Widget channelTile(Map<String, dynamic> c) {
      final id = c['_id'] as String;
      final isVoice = voiceCapableChannel(c);
      final unread = store.isUnread(id);
      var voiceStatus = channelVoiceStatus(store.voiceStates[id]);
      if (voice.channelId == id) {
        voiceStatus = strongestVoiceStatus(
          voiceStatus,
          participantVoiceStatus(
            camera: voice.video,
            screenshare: voice.screenshare,
          ),
        );
      }
      final showUnread = unread && id != channelId;

      void joinOnDoubleClick() {
        if (shouldJoinOnDoubleClick(
          available: doubleClickJoinAvailable,
          enabled: settings.joinOnDoubleClick,
          isVoice: isVoice,
          inCall: voice.channelId == id,
          canConnect: store.can(id, Perm.connect),
        )) {
          voice.connect(id);
        }
      }

      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: GestureDetector(
              onSecondaryTapUp: (details) => showContextMenu(
                context,
                details.globalPosition,
                menus.channelMenu(context, c),
              ),
              onLongPressStart: (details) => showContextMenu(
                context,
                details.globalPosition,
                menus.channelMenu(context, c),
              ),
              child: DoubleClickJoinListener(
                tapKey: id,
                onDoubleTap: joinOnDoubleClick,
                child: MenuButton(
                  height: phone ? 48 : 36,
                  selected: id == channelId,
                  active: unread,
                  leading: Icon(
                    isVoice ? Icons.headset_mic_outlined : Icons.tag,
                    size: 20,
                  ),
                  title: Text(c['name'] as String? ?? 'Unnamed'),
                  trailing: showUnread || voiceStatus != VoiceStatus.none
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 6,
                          children: [
                            if (voiceStatus != VoiceStatus.none)
                              Icon(
                                voiceStatusIcon(voiceStatus),
                                size: 14,
                                color: voice.channelId == id
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            if (showUnread)
                              UnreadDot(count: store.mentionCount(id)),
                          ],
                        )
                      : null,
                  onTap: () => context.goPath('/server/$serverId/channel/$id'),
                ),
              ),
            ),
          ),
          if (isVoice) VoiceChannelPreview(channelId: id, serverId: serverId),
        ],
      );
    }

    return Column(
      children: [
        InkWell(
          onTap: () => showServerActionsSheet(context, server),
          child: Container(
            height: banner != null ? 120 : 48,
            width: double.infinity,
            decoration: banner != null
                ? BoxDecoration(
                    image: DecorationImage(
                      image: netImageProvider(banner),
                      fit: BoxFit.cover,
                    ),
                  )
                : null,
            alignment: banner != null
                ? Alignment.bottomLeft
                : Alignment.centerLeft,
            padding: banner != null
                ? const EdgeInsets.fromLTRB(Gap.lg, 12, Gap.sm, 10)
                : const EdgeInsets.only(left: Gap.lg, right: Gap.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (serverBadgeKind(server['flags']) != null) ...[
                  ServerBadge(
                    flags: server['flags'],
                    size: 16,
                    color: banner != null ? Colors.white : cs.primary,
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    server['name'] as String? ?? '',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: banner != null ? Colors.white : cs.onSurface,
                      shadows: banner != null
                          ? const [Shadow(blurRadius: 4)]
                          : null,
                    ),
                  ),
                ),
                if (store.canInServer(serverId, Perm.manageChannel))
                  IconButton(
                    icon: Icon(
                      Icons.add,
                      size: 20,
                      color: banner != null ? Colors.white : cs.onSurface,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    visualDensity: VisualDensity.compact,
                    tooltip: tr('Create'),
                    onPressed: () => _createMenu(context, serverId),
                  ),
                Icon(
                  Icons.expand_more,
                  size: 20,
                  color: banner != null ? Colors.white : cs.onSurface,
                ),
              ],
            ),
          ),
        ),
        ViewAsBanner(serverId: serverId),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              for (final cat in categories) ...[
                GestureDetector(
                  onSecondaryTapUp: (details) => showContextMenu(
                    context,
                    details.globalPosition,
                    menus.categoryMenu(context, serverId, cat.toMap()),
                  ),
                  onLongPressStart: (details) => showContextMenu(
                    context,
                    details.globalPosition,
                    menus.categoryMenu(context, serverId, cat.toMap()),
                  ),
                  child: InkWell(
                    onTap: () => toggleCategory(cat.id),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Gap.lg,
                        Gap.xl - 5,
                        Gap.lg,
                        Gap.md,
                      ),
                      child: Row(
                        children: [
                          AnimatedRotation(
                            turns: collapsed.contains(cat.id) ? 0 : 0.25,
                            duration: const Duration(milliseconds: 200),
                            child: Icon(
                              Icons.chevron_right,
                              size: 16,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: Gap.sm),
                          Expanded(
                            child: Text(
                              cat.title.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!collapsed.contains(cat.id))
                  for (final id in cat.channelIds)
                    if (store.channels[id] != null)
                      channelTile(store.channels[id]!),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _createMenu(BuildContext context, String serverId) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (s) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tag),
              title: Text(tr('Create channel')),
              onTap: () => Navigator.pop(s, 'channel'),
            ),
            ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(tr('Create category')),
              onTap: () => Navigator.pop(s, 'category'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'channel') {
      await showCreateChannel(context, serverId);
    } else {
      await showCreateCategory(context, serverId);
    }
  }
}

/// Server overflow menu shown as a bottom sheet — shared by the desktop
/// sidebar header and the phone channel-list screen.
Future<void> showServerActionsSheet(
  BuildContext context,
  Map<String, dynamic> server,
) async {
    final store = context.read<ClientStore>();
    final serverId = server['_id'] as String? ?? '';
    final isOwner = store.hasOwnerPrivileges(serverId);
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Server info'),
              onTap: () => Navigator.pop(c, 'info'),
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Server settings'),
              onTap: () => Navigator.pop(c, 'settings'),
            ),
            if (store.canPreviewRole(serverId))
              ListTile(
                leading: const Icon(Icons.visibility_outlined),
                title: Text(tr('View server as')),
                onTap: () => Navigator.pop(c, 'view-as'),
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(tr('Create channel')),
              onTap: () => Navigator.pop(c, 'channel'),
            ),
            ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: const Text('Notification options'),
              onTap: () => Navigator.pop(c, 'notif'),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: Text(tr('Copy ID')),
              onTap: () => Navigator.pop(c, 'copy'),
            ),
            ListTile(
              leading: Icon(Icons.logout, color: c.cs.error),
              title: Text(
                isOwner ? 'Delete server' : 'Leave server',
                style: TextStyle(color: c.cs.error),
              ),
              onTap: () => Navigator.pop(c, 'leave'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'info':
        showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(server['name'] as String? ?? ''),
            content: Text(
              (server['description'] as String?) ?? 'No description.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(tr('Close')),
              ),
            ],
          ),
        );
      case 'settings':
        showServerSettings(context, serverId);
      case 'view-as':
        await showViewAsRoleModal(context, serverId);
      case 'notif':
        await showNotificationOptions(context, 'server', serverId);
      case 'channel':
        final name = await promptText(
          context,
          tr('Create channel'),
          label: tr('Channel Name'),
          action: tr('Create'),
        );
        if (name == null || name.isEmpty || !context.mounted) return;
        try {
          final ch = ((await store.api.post('/servers/$serverId/channels', {
            'type': 'Text',
            'name': name,
          })) as Map).cast<String, dynamic>();
          store.channels[ch['_id']] = ch;
          (server['channels'] as List).add(ch['_id']);
          store.refresh();
        } catch (e) {
          if (context.mounted) showSnack(context, errorText(e));
        }
      case 'copy':
        await copyText(context, serverId);
      case 'leave':
        if (await confirm(
          context,
          isOwner ? 'Delete server?' : 'Leave server?',
          isOwner
              ? 'This cannot be undone.'
              : 'You will need an invite to rejoin.',
          action: isOwner ? 'Delete' : 'Leave',
        )) {
          await store.leaveServer(serverId);
          if (context.mounted) context.goPath('/app');
        }
    }
}
