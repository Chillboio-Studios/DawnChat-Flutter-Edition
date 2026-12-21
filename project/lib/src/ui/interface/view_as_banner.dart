import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../modals/view_as_role_modal.dart';

String _plural(int count, String one, String other) => count == 1
    ? one.replaceAll('#', '$count')
    : other.replaceAll('#', '$count');

/// Persistent banner shown while a server is being previewed as one or more
/// roles. This mirrors the web client's `ViewAsBanner`, including the warning
/// that channels withheld from the real user cannot be evaluated here.
class ViewAsBanner extends StatelessWidget {
  const ViewAsBanner({super.key, required this.serverId, this.compact = false});

  final String serverId;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    if (!store.isPreviewingServer(serverId)) return const SizedBox.shrink();
    final server = store.servers[serverId] ?? const {};
    final roles = store.previewRoles(serverId);
    final names = roles
        .map((role) => role['name'] as String? ?? role['_id'] as String)
        .join(', ');
    final ids = ((server['channels'] as List?) ?? const []).cast<String>();

    // Channels hidden by the preview are intentionally removed from the list.
    // This count makes that behavior visible instead of looking like data loss.
    final hiddenForRole = ids
        .where(
          (id) => store.channels.containsKey(id) && !store.channelVisible(id),
        )
        .length;

    // If the real user cannot access a channel, the server never syncs it to
    // this client at all; its overrides then cannot even be evaluated locally.
    final notSynced = ids.where((id) => !store.channels.containsKey(id)).length;

    final cs = context.cs;
    final vertical = compact ? Gap.sm : Gap.md;
    return Container(
      margin: EdgeInsets.fromLTRB(Gap.md, compact ? Gap.sm : Gap.md, Gap.md, 0),
      padding: EdgeInsets.symmetric(horizontal: Gap.md, vertical: vertical),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: br(Radii.md),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.visibility_outlined, size: 18, color: cs.primary),
              const SizedBox(width: Gap.sm),
              Expanded(
                child: Text(
                  roles.isEmpty
                      ? tr('Viewing as no roles')
                      : tr('Viewing as {name}', {'name': names}),
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                    fontSize: compact ? 12 : 13,
                  ),
                ),
              ),
            ],
          ),
          if (hiddenForRole > 0) ...[
            const SizedBox(height: Gap.xs),
            Text(
              tr(
                _plural(
                  hiddenForRole,
                  '# channel hidden for this role',
                  '# channels hidden for this role',
                ),
              ),
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
          if (notSynced > 0) ...[
            const SizedBox(height: Gap.xs),
            Text(
              tr(
                _plural(
                  notSynced,
                  "# channel you can't access isn't included, so this may not be a full picture",
                  "# channels you can't access aren't included, so this may not be a full picture",
                ),
              ),
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: Gap.xs),
          Wrap(
            spacing: Gap.xs,
            runSpacing: 0,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: Gap.sm),
                ),
                onPressed: () => showViewAsRoleModal(context, serverId),
                child: Text(tr('Change roles')),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: Gap.sm),
                  foregroundColor: cs.error,
                ),
                onPressed: () => context.read<ClientStore>().setViewAs(),
                child: Text(tr('Stop viewing')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Wrapper that applies view-as navigation semantics around a channel page
/// without owning the message implementation itself.
///
/// * A channel hidden for the previewed role redirects back to the server.
/// * On phones it also mounts the compact persistent banner (desktop uses the
///   banner in the channel sidebar).
class RolePreviewChannelGate extends StatelessWidget {
  const RolePreviewChannelGate({
    super.key,
    required this.channel,
    required this.child,
  });

  final Json channel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final channelId = channel['_id'] as String;
    final serverId = channel['server'] as String?;
    if (serverId == null || !store.isPreviewingServer(serverId)) return child;

    if (!store.channelVisible(channelId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.goPath('/server/$serverId');
      });
      return const SizedBox.shrink();
    }

    if (screenClassOf(MediaQuery.sizeOf(context)) != ScreenClass.phone) {
      return child;
    }
    return Column(
      children: [
        ViewAsBanner(serverId: serverId, compact: true),
        Expanded(child: child),
      ],
    );
  }
}

/// Gates message history, search and pins behind ReadMessageHistory while a
/// role preview is active, mirroring the web client's `canReadHistory` guard
/// in `TextChannel`. Outside a preview the child always renders: members who
/// can see the channel at all already hold this permission through the normal
/// calculation.
class RolePreviewHistoryGate extends StatelessWidget {
  const RolePreviewHistoryGate({
    super.key,
    required this.channel,
    required this.child,
  });

  final Json channel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final serverId = channel['server'] as String?;
    if (serverId == null || !store.isPreviewingServer(serverId)) return child;
    if (store.can(channel['_id'] as String, Perm.readMessageHistory)) {
      return child;
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.lg),
        child: Text(
          tr("This role can't read the message history in this channel."),
          textAlign: TextAlign.center,
          style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 15),
        ),
      ),
    );
  }
}

/// Replacement for the interactive composer during preview mode.
///
/// Preview permissions may include SendMessage, but the preview itself is
/// intentionally read-only. Returning a static strip rather than merely
/// ignoring pointer events also blocks hardware-keyboard input and paste/drop
/// paths, so composition is unambiguously inert.
class RolePreviewComposerLock extends StatelessWidget {
  const RolePreviewComposerLock({
    super.key,
    required this.channel,
    required this.child,
  });

  final Json channel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final serverId = channel['server'] as String?;
    if (serverId == null || !store.serverReadOnly(serverId)) return child;
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.md),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(
          horizontal: Gap.lg,
          vertical: Gap.md,
        ),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: br(Radii.xl),
        ),
        child: Row(
          children: [
            Icon(Icons.visibility_outlined, size: 20, color: cs.primary),
            const SizedBox(width: Gap.md),
            Expanded(
              child: Text(
                tr('Role preview is read-only — sending is disabled.'),
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
