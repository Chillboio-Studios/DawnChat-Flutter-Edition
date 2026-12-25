import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../state/settings_store.dart';
import '../../theme/tokens.dart';
import '../modals/server_modals.dart';
import 'home_page.dart' show PageHeader;
import 'server_rail.dart';
import 'sidebars.dart';

/// `/communities` landing. Accounts with servers never browse a separate
/// server-list page — the rail IS the server list, one navigation system on
/// every platform — so this route forwards to the last/first server's
/// channel browsing surface. Only zero-server accounts see content here:
/// the create-or-join empty state.
class CommunitiesLanding extends StatelessWidget {
  const CommunitiesLanding({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final cs = context.cs;

    if (store.servers.isNotEmpty) {
      final target = communitiesTargetPath(store, settings);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.goPath(target);
      });
      return const SizedBox.shrink();
    }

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
          child: Center(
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
          ),
        ),
      ],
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
