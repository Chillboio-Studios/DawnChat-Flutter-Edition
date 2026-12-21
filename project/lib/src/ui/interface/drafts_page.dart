import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../state/draft_store.dart';
import '../../theme/tokens.dart';
import 'home_page.dart' show PageHeader;

/// Lists every conversation that has unsent composer state persisted by
/// [DraftStore]. The web client exposes pending-send rows inside channels but
/// has no cross-channel draft index; this is the Flutter-native surface for
/// the account-scoped persistent drafts added to the state layer.
class DraftsPage extends StatelessWidget {
  const DraftsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final drafts = context.watch<DraftStore>();
    final cs = context.cs;
    final channels = drafts.draftChannels.toList()
      ..sort((a, b) {
        final ca = store.channels[a];
        final cb = store.channels[b];
        final xa = (ca?['last_message_id'] as String?) ?? a;
        final xb = (cb?['last_message_id'] as String?) ?? b;
        return xb.compareTo(xa);
      });

    return Column(
      children: [
        PageHeader(
          icon: const Icon(Icons.drafts_outlined),
          title: Text(tr('Drafts')),
          subtitle: Text(
            channels.length == 1
                ? tr('1 unsent draft')
                : tr('{count} unsent drafts', {'count': channels.length}),
          ),
        ),
        Expanded(
          child: channels.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Gap.md,
                    children: [
                      Icon(
                        Icons.drafts_outlined,
                        size: 56,
                        color: cs.onSurfaceVariant,
                      ),
                      Text(
                        tr('No unsent drafts'),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      Text(
                        tr('Messages you start typing will appear here.'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(Gap.md),
                  itemCount: channels.length,
                  itemBuilder: (context, index) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: _DraftTile(channelId: channels[index]),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _DraftTile extends StatelessWidget {
  const _DraftTile({required this.channelId});

  final String channelId;

  String _preview(DraftStore drafts) {
    final text = drafts.textFor(channelId).trim();
    if (text.isNotEmpty) return text.replaceAll(RegExp(r'\s+'), ' ');
    final files = drafts.filesFor(channelId).length;
    if (files > 0) {
      return tr('{count, plural, one {# attachment} other {# attachments}}', {
        'count': files,
      });
    }
    if (drafts.editingIn(channelId) != null) return tr('Editing a message');
    final replies = drafts.repliesFor(channelId).length;
    if (replies > 0) {
      return tr(
        '{count, plural, one {Replying to # message} other {Replying to # messages}}',
        {'count': replies},
      );
    }
    return tr('Draft');
  }

  Future<void> _clear(BuildContext context) async {
    final drafts = context.read<DraftStore>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Clear draft?')),
        content: Text(
          tr(
            'The unsent text, replies and attachments in this draft will be discarded.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Clear')),
          ),
        ],
      ),
    );
    if (confirmed == true) drafts.dropChannel(channelId);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final drafts = context.watch<DraftStore>();
    final cs = context.cs;
    final channel = store.channels[channelId];
    final serverId = channel?['server'] as String?;
    final server = serverId == null ? null : store.servers[serverId];
    final files = drafts.filesFor(channelId).length;
    final replies = drafts.repliesFor(channelId).length;
    final editing = drafts.editingIn(channelId) != null;

    final destination = channel == null
        ? null
        : serverId != null
        ? '/server/$serverId/channel/$channelId'
        : '/channel/$channelId';

    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.sm),
      child: Material(
        color: cs.surfaceContainerHigh,
        borderRadius: br(Radii.lg),
        child: InkWell(
          borderRadius: br(Radii.lg),
          onTap: destination == null ? null : () => context.goPath(destination),
          child: Padding(
            padding: const EdgeInsets.all(Gap.md),
            child: Row(
              spacing: Gap.md,
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: cs.primaryContainer,
                  child: Icon(
                    serverId != null
                        ? Icons.tag
                        : channel?['channel_type'] == 'DirectMessage'
                        ? Icons.alternate_email
                        : channel?['channel_type'] == 'SavedMessages'
                        ? Icons.sticky_note_2_outlined
                        : Icons.grid_3x3,
                    size: 20,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Text(
                        channel == null
                            ? tr('Unavailable conversation')
                            : store.channelName(channel),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (server != null)
                        Text(
                          server['name'] as String? ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      Text(
                        _preview(drafts),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: cs.onSurface),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: Gap.sm,
                        runSpacing: Gap.xs,
                        children: [
                          if (editing) _MetaChip(label: tr('edit')),
                          if (replies > 0)
                            _MetaChip(
                              label: tr(
                                '{count, plural, one {# reply} other {# replies}}',
                                {'count': replies},
                              ),
                            ),
                          if (files > 0)
                            _MetaChip(
                              label: tr(
                                '{count, plural, one {# file} other {# files}}',
                                {'count': files},
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tr('Clear draft'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _clear(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: br(Radii.sm),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
      ),
    );
  }
}
