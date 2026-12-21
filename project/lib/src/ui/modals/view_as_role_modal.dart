import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/css_colour.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import 'app_dialog.dart';

/// Modal for choosing one or more roles to preview, mirroring the web
/// client's `ViewAsRoleModal`. Selecting no roles previews the server with
/// only its default/everyone permissions.
Future<void> showViewAsRoleModal(BuildContext context, String serverId) {
  final store = context.read<ClientStore>();
  final selected = <String>{...?store.previewRoleIdsFor(serverId)};

  return showAppDialog<void>(
    context,
    title: tr('View server as'),
    maxWidth: 430,
    content: StatefulBuilder(
      builder: (context, setState) {
        final server = store.servers[serverId] ?? const {};
        final roles =
            (server['roles'] as Map?)?.cast<String, dynamic>() ?? const {};
        final ordered = roles.keys.toList()
          ..sort((a, b) {
            double rank(String id) =>
                (((roles[id] as Map?)?['rank']) as num?)?.toDouble() ?? 0;
            return rank(a).compareTo(rank(b));
          });
        final selectable = ordered
            .where((id) => store.canPreviewRole(serverId, id))
            .toList();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Choose the roles to preview. Selecting no roles previews everyone permissions.',
              ),
              style: TextStyle(
                fontSize: 12,
                color: context.cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: Gap.md),
            if (selectable.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.lg),
                child: Text(tr('No previewable roles')),
              )
            else
              for (final id in selectable)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: selected.contains(id),
                  secondary: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color:
                          parseCssColour(
                            (roles[id] as Map?)?['colour'] as String?,
                          ) ??
                          context.cs.outlineVariant,
                    ),
                  ),
                  title: Text(
                    (roles[id] as Map?)?['name'] as String? ?? id,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onChanged: (_) => setState(() {
                    if (!selected.remove(id)) selected.add(id);
                  }),
                ),
          ],
        );
      },
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('View'),
        onPressed: () async {
          context.read<ClientStore>().setViewAs(serverId, selected);
          return null;
        },
      ),
    ],
  );
}
