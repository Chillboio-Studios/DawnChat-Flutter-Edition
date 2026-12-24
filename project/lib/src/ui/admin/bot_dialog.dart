import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';
import 'admin_dialog.dart';

/// Bot editor copying the Python temp panel's bot edit dialog: a heading
/// carrying the bot ID, eyebrow-cased field labels, and a primary save
/// action. The Go backend currently exposes owner reassignment only, so the
/// dialog is scoped to ownership plus destructive actions.
Future<void> showAdminBotDialog(
  BuildContext context,
  Map<String, dynamic> bot, {
  required Future<void> Function() onChanged,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => AdminBotDialog(bot: bot, onChanged: onChanged),
  );
}

class AdminBotDialog extends StatefulWidget {
  const AdminBotDialog({super.key, required this.bot, required this.onChanged});
  final Map<String, dynamic> bot;
  final Future<void> Function() onChanged;

  @override
  State<AdminBotDialog> createState() => _AdminBotDialogState();
}

class _AdminBotDialogState extends State<AdminBotDialog> {
  late final TextEditingController owner;
  bool busy = false;
  String? error;
  String? notice;

  String get botId => '${widget.bot['id'] ?? widget.bot['_id']}';
  String get botName =>
      '${widget.bot['username']}#${widget.bot['discriminator']}';

  @override
  void initState() {
    super.initState();
    owner = TextEditingController(
      text: widget.bot['owner'] as String? ?? '',
    );
  }

  @override
  void dispose() {
    owner.dispose();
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

  Future<void> resetToken(ClientStore store) async {
    final confirmed = await adminConfirm(
      context,
      title: tr('Reset bot token?'),
      message: tr(
        'Invalidate the current token for {name} and generate a new one? '
        'Any running instance of this bot will stop working.',
        {'name': botName},
      ),
      confirmLabel: tr('Reset token'),
    );
    if (!confirmed || !mounted) return;
    var token = '';
    await run(() async {
      final res =
          await store.api.post('/admin/bots/$botId/reset-token', {}) as Map;
      token = '${res['token'] ?? ''}';
    });
    if (!mounted || token.isEmpty) return;
    await showAdminBotTokenDialog(context, token);
  }

  Future<void> deleteBot(ClientStore store) async {
    final confirmed = await adminConfirm(
      context,
      title: tr('Delete bot permanently?'),
      message: tr(
        'Permanently delete the bot account {name} and its user record? '
        'This cannot be undone.',
        {'name': botName},
      ),
      confirmLabel: tr('Delete permanently'),
    );
    if (!confirmed || !mounted) return;
    final navigator = Navigator.of(context);
    await run(() async {
      await store.api.delete('/admin/bots/$botId');
    });
    if (!mounted) return;
    if (error == null) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<ClientStore>();
    final canManage = store.canAdmin(ClientStore.adminManageBots);
    final ownerId = widget.bot['owner'] as String? ?? '';

    return AdminDialogShell(
      maxWidth: 560,
      header: AdminDialogHeader(
        title: botName,
        meta: 'ID: $botId',
        tags: [AdminTag.neutral('BOT')],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const AdminEyebrow('Bot ownership'),
          const SizedBox(height: 10),
          Text(
            '${tr('Current owner ID')}: $ownerId',
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              color: context.cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: owner,
            enabled: canManage && !busy,
            decoration: adminInputDecoration(
              tr('Owner user ID'),
              hint: tr('26-character user ID'),
            ),
          ),
          if (canManage) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                AdminActionButton(
                  label: tr('Save owner'),
                  kind: AdminActionKind.primary,
                  busy: busy,
                  onPressed: () {
                    if (owner.text.trim().isEmpty) return;
                    run(() async {
                      await store.api.patch('/admin/bots/$botId', {
                        'owner': owner.text.trim(),
                      });
                    }, doneNotice: tr('Bot owner updated.'));
                  },
                ),
                const SizedBox(width: 8),
                AdminActionButton(
                  label: tr('Reset token'),
                  busy: busy,
                  onPressed: () => resetToken(store),
                ),
              ],
            ),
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
                          tr('Permanently removes the bot, its user account, '
                              'and all of its messages and sessions.'),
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
                    label: tr('Delete bot'),
                    kind: AdminActionKind.danger,
                    busy: busy,
                    onPressed: () => deleteBot(store),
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
}

/// Token reveal dialog copied from the Python panel's `_token_dialog`: the
/// freshly generated token in a read-only mono field with a copy action —
/// replacing the old copy-to-clipboard-and-pray snackbar flow.
Future<void> showAdminBotTokenDialog(BuildContext context, String token) {
  return showDialog<void>(
    context: context,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('Bot token regenerated'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => Navigator.of(c).pop(),
                  ),
                ],
              ),
              Text(
                tr('The previous token has been invalidated. Copy the new '
                    'token now and update the bot\'s environment — it will '
                    'not be shown again.'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(c).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              const AdminEyebrow('New bot authentication token · x-bot-token'),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Theme.of(c).colorScheme.outlineVariant,
                  ),
                  color: Theme.of(c)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.4),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        token,
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_outlined, size: 16),
                      tooltip: tr('Copy token'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: token));
                        if (!c.mounted) return;
                        showSnack(c, tr('Token copied to clipboard.'));
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  AdminActionButton(
                    label: tr('Close window'),
                    onPressed: () => Navigator.of(c).pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
