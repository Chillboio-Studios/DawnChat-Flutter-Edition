import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../core/links.dart';
import '../../state/settings_store.dart';
import '../../theme/tokens.dart';
import '../modals/app_dialog.dart';
import '../widgets.dart';

/// Opens the multi-account chooser used by the self menu and login flow.
Future<void> showAccountSwitcher(BuildContext context) {
  return showAppDialog<void>(
    context,
    title: tr('Choose an account'),
    maxWidth: 440,
    content: const AccountSwitcherPanel(),
  );
}

/// Account list with cached labels/avatars. Sessions are keyed by host as well
/// as user id, so accounts from custom instances are shown in the same list
/// with their instance host as the subtitle.
class AccountSwitcherPanel extends StatelessWidget {
  const AccountSwitcherPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final sessions = settings.accountSessions;
    final active = settings.activeSessionFor(store.host);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (store.switchingAccount) const LinearProgressIndicator(),
        if (sessions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              tr('No saved accounts'),
              textAlign: TextAlign.center,
              style: TextStyle(color: context.cs.onSurfaceVariant),
            ),
          )
        else
          for (final session in sessions)
            _AccountTile(
              session: session,
              active: active?.scope == session.scope &&
                  store.host == session.host,
              busy: store.switchingAccount,
            ),
        if (active != null) ...[
          const SizedBox(height: Gap.sm),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_add_alt_1_outlined),
            title: Text(tr('Add an account')),
            subtitle: Text(
              tr('Keep this account signed in for fast switching'),
            ),
            onTap: store.switchingAccount
                ? null
                : () async {
                    Navigator.of(context).pop();
                    try {
                      await store.stowActiveAccount();
                    } catch (e) {
                      if (context.mounted) showSnack(context, errorText(e));
                    }
                  },
          ),
        ],
      ],
    );
  }
}

class _AccountTile extends StatefulWidget {
  const _AccountTile({
    required this.session,
    required this.active,
    required this.busy,
  });

  final AccountSession session;
  final bool active;
  final bool busy;

  @override
  State<_AccountTile> createState() => _AccountTileState();
}

class _AccountTileState extends State<_AccountTile> {
  bool _removing = false;

  Future<void> _switch() async {
    final store = context.read<ClientStore>();
    if (widget.active) {
      Navigator.of(context).pop();
      return;
    }
    try {
      await store.switchToAccount(
        widget.session.host,
        widget.session.userId,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _remove() async {
    final store = context.read<ClientStore>();
    final label = widget.session.cachedName ??
        '${tr('User')} ${widget.session.userId}';
    final confirmed = await showAppDialog<bool>(
      context,
      title: tr('Remove saved account?'),
      content: Text(
        '${tr('This signs out the remembered session on this device when possible.')}\n\n$label',
      ),
      actions: [
        DlgAction(tr('Cancel')),
        DlgAction(
          tr('Remove'),
          destructive: true,
          onPressed: () async => true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    try {
      await store.removeAccount(
        widget.session.userId,
        targetHost: widget.session.host,
      );
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final hostLabel = session.host ?? dawnchatHost;
    final title = session.cachedName ?? '${tr('User')} ${session.userId}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: UserAvatar(
        userId: session.userId,
        url: session.cachedAvatar,
        fallbackName: title,
        size: 36,
      ),
      title: Text(title, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        hostLabel,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.active)
            Icon(Icons.check_circle, size: 20, color: context.cs.primary),
          if (!widget.active)
            IconButton(
              tooltip: tr('Remove saved account'),
              visualDensity: VisualDensity.compact,
              onPressed: widget.busy || _removing ? null : _remove,
              icon: _removing
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline, size: 20),
            ),
        ],
      ),
      onTap: widget.busy || _removing ? null : _switch,
    );
  }
}
