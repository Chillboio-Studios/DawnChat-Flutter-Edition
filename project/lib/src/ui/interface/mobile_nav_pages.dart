import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../theme/tokens.dart';
import '../modals/server_modals.dart';
import '../widgets.dart';
import 'home_page.dart' show PageHeader;
import 'sidebars.dart';

/// Phone destination listing the joined communities. This is the Flutter
/// equivalent of the Android client's Communities tab: choosing a server opens
/// its full-screen channel list rather than jumping directly into a channel.
class CommunitiesPage extends StatelessWidget {
  const CommunitiesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final servers = store.serverList;

    return Column(
      children: [
        PageHeader(
          icon: const Icon(Icons.groups_outlined),
          title: Text(tr('Communities')),
          actions: [
            IconButton(
              tooltip: tr('Create or join a server'),
              icon: const Icon(Icons.add),
              onPressed: () => showCreateOrJoinServer(context),
            ),
          ],
        ),
        Expanded(
          child: servers.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(Gap.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: Gap.md,
                      children: [
                        Icon(
                          Icons.groups_outlined,
                          size: 56,
                          color: cs.onSurfaceVariant,
                        ),
                        Text(
                          tr('No communities yet'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          tr('Create or join a server to get started.'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        FilledButton.icon(
                          onPressed: () => showCreateOrJoinServer(context),
                          icon: const Icon(Icons.add),
                          label: Text(tr('Create or join')),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(Gap.md),
                  itemCount: servers.length,
                  itemBuilder: (context, index) =>
                      _CommunityTile(server: servers[index]),
                ),
        ),
      ],
    );
  }
}

class _CommunityTile extends StatelessWidget {
  const _CommunityTile({required this.server});

  final Json server;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final id = server['_id'] as String;
    final channels = store.channelsOfServer(id);
    final unread = channels.any((c) => store.isUnread(c['_id'] as String));
    final mentions = channels.fold<int>(
      0,
      (total, c) => total + store.mentionCount(c['_id'] as String),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.sm),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: br(Radii.lg),
        child: InkWell(
          borderRadius: br(Radii.lg),
          onTap: () => context.goPath('/server/$id'),
          child: Padding(
            padding: const EdgeInsets.all(Gap.md),
            child: Row(
              spacing: Gap.md,
              children: [
                IconAvatar(
                  url: store.api.fileUrl(
                    'icons',
                    server['icon'] as Map?,
                    width: 128,
                  ),
                  name: server['name'] as String? ?? '?',
                  size: 44,
                  square: false,
                  forceCircle: true,
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(
                        children: [
                          if (serverBadgeKind(server['flags']) != null) ...[
                            ServerBadge(flags: server['flags'], size: 15),
                            const SizedBox(width: 5),
                          ],
                          Expanded(
                            child: Text(
                              server['name'] as String? ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        tr('{count} channels', {'count': channels.length}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (unread) UnreadDot(count: mentions),
                Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Phone destination containing the same home conversation list used by the
/// drawer/sidebar: Home, Friends, Saved Notes, Drafts and direct messages.
class ConversationsPage extends StatelessWidget {
  const ConversationsPage({super.key});

  @override
  Widget build(BuildContext context) => const HomeSidebar();
}
