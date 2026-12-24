import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';
import 'admin_dialog.dart';

/// Server editor copying the Python temp panel's server dialog: eyebrow
/// sections, a bordered flag grid, an ownership panel, and a red danger zone —
/// consolidating what used to be three separate popups (edit, transfer,
/// delete) into the one dialog.
Future<void> showAdminServerDialog(
  BuildContext context,
  Map<String, dynamic> server, {
  required Future<void> Function() onChanged,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => AdminServerDialog(server: server, onChanged: onChanged),
  );
}

class AdminServerDialog extends StatefulWidget {
  const AdminServerDialog({
    super.key,
    required this.server,
    required this.onChanged,
  });
  final Map<String, dynamic> server;
  final Future<void> Function() onChanged;

  @override
  State<AdminServerDialog> createState() => _AdminServerDialogState();
}

class _AdminServerDialogState extends State<AdminServerDialog> {
  late final TextEditingController name;
  late final TextEditingController description;
  late final TextEditingController newOwner;
  late bool discoverable;
  late bool nsfw;
  late bool analytics;
  late bool official;
  late bool verified;

  bool busy = false;
  String? error;
  String? notice;

  String get serverId => '${widget.server['id'] ?? widget.server['_id']}';

  @override
  void initState() {
    super.initState();
    final s = widget.server;
    name = TextEditingController(text: s['name'] as String? ?? '');
    description = TextEditingController(text: s['description'] as String? ?? '');
    newOwner = TextEditingController();
    discoverable = s['discoverable'] == true;
    nsfw = s['nsfw'] == true;
    analytics = s['analytics'] == true;
    final flags = (s['flags'] as Map?) ?? const {};
    official = flags['com.dawnchat.flags.Official'] == true;
    verified = flags['com.dawnchat.flags.Verified'] == true;
  }

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    newOwner.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action, {String? doneNotice}) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await action();
      await widget.onChanged();
      if (!mounted) return;
      setState(() {
        busy = false;
        notice = doneNotice;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = errorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<ClientStore>();
    final s = widget.server;
    final canEdit = store.canAdmin(ClientStore.adminEditServers);
    final ownerId = s['owner'] as String? ?? s['owner_id'] as String? ?? '';

    return AdminDialogShell(
      maxWidth: 640,
      header: AdminDialogHeader(
        title: s['name'] as String? ?? '',
        meta: 'ID: $serverId',
        tags: [
          if (official) AdminTag.official('OFFICIAL'),
          if (verified) AdminTag.verified('VERIFIED'),
          if (discoverable) AdminTag.good('PUBLIC'),
          if (nsfw) AdminTag.danger('18+'),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const AdminEyebrow('Server details & instance flags'),
          const SizedBox(height: 10),
          TextField(
            controller: name,
            enabled: canEdit && !busy,
            decoration: adminInputDecoration(tr('Server name')),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: description,
            enabled: canEdit && !busy,
            maxLines: 4,
            minLines: 3,
            decoration: adminInputDecoration(
              tr('Server description'),
              hint: tr('Enter server description'),
            ),
          ),
          const SizedBox(height: 12),
          AdminPanel(
            child: Wrap(
              spacing: 18,
              runSpacing: 4,
              children: [
                _flag(tr('Official platform server'), official,
                    (v) => setState(() => official = v), canEdit),
                _flag(tr('Verified server'), verified,
                    (v) => setState(() => verified = v), canEdit),
                _flag(tr('Discoverable in public directory'), discoverable,
                    (v) => setState(() => discoverable = v), canEdit),
                _flag(tr('Age-restricted (18+)'), nsfw,
                    (v) => setState(() => nsfw = v), canEdit),
                _flag(tr('Analytics enabled'), analytics,
                    (v) => setState(() => analytics = v), canEdit),
              ],
            ),
          ),
          if (canEdit) ...[
            const SizedBox(height: 12),
            AdminActionButton(
              label: tr('Save server changes'),
              kind: AdminActionKind.primary,
              busy: busy,
              onPressed: () => run(() async {
                await store.api.patch('/admin/servers/$serverId', {
                  'name': name.text.trim(),
                  'description': description.text.trim(),
                  'discoverable': discoverable,
                  'nsfw': nsfw,
                  'analytics': analytics,
                  'official': official,
                  'verified': verified,
                });
              }, doneNotice: tr('Server saved.')),
            ),
          ],
          const SizedBox(height: 16),
          AdminPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AdminEyebrow('Server ownership'),
                const SizedBox(height: 8),
                Text(
                  '${tr('Current owner ID')}: $ownerId',
                  style: TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    color: context.cs.onSurfaceVariant,
                  ),
                ),
                if (canEdit) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: newOwner,
                          enabled: !busy,
                          decoration: adminInputDecoration(
                            tr('New owner user ID'),
                            hint: tr('26-character user ID'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AdminActionButton(
                        label: tr('Transfer ownership'),
                        busy: busy,
                        onPressed: () {
                          if (newOwner.text.trim().isEmpty) return;
                          run(() async {
                            await store.api.post(
                              '/admin/servers/$serverId/transfer',
                              {'user_id': newOwner.text.trim()},
                            );
                            newOwner.clear();
                          }, doneNotice: tr('Ownership transferred.'));
                        },
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (canEdit) ...[
            const SizedBox(height: 16),
            AdminDangerZone(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AdminEyebrow('Danger zone'),
                        const SizedBox(height: 4),
                        Text(
                          tr('Permanently removes the server, its channels, '
                              'and its member records.'),
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFF59D8E),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  AdminActionButton(
                    label: tr('Delete server'),
                    kind: AdminActionKind.danger,
                    busy: busy,
                    onPressed: () async {
                      final navigator = Navigator.of(context);
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          title: Text(tr('Delete server permanently?')),
                          content: Text(
                            tr('This permanently deletes "{name}" and all its '
                                'channels, messages, roles and members data. '
                                'This cannot be undone.', {
                              'name': '${widget.server['name']}',
                            }),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: Text(tr('Cancel')),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: context.cs.error,
                              ),
                              onPressed: () => Navigator.pop(c, true),
                              child: Text(tr('Delete permanently')),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true || !mounted) return;
                      await run(() async {
                        await store.api.delete('/admin/servers/$serverId');
                      });
                      if (!mounted) return;
                      if (error == null) navigator.pop();
                    },
                  ),
                ],
              ),
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                style: TextStyle(color: context.cs.error, fontSize: 12),
              ),
            ),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                notice!,
                style: const TextStyle(color: Color(0xFFA9EAC4), fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _flag(
    String label,
    bool value,
    ValueChanged<bool> onChanged,
    bool enabled,
  ) {
    return SizedBox(
      width: 240,
      child: InkWell(
        onTap: enabled && !busy ? () => onChanged(!value) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkbox(
              value: value,
              onChanged:
                  enabled && !busy ? (v) => onChanged(v ?? false) : null,
              visualDensity: VisualDensity.compact,
            ),
            Flexible(
              child: Text(label, style: const TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}
