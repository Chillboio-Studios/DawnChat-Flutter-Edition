import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../core/links.dart';
import '../../router.dart';
import '../../state/settings_store.dart';
import '../settings/settings_page.dart';
import '../widgets.dart';
import 'home_page.dart';
import '../../core/i18n.dart';

/// Sends the user back to where they last were (PWA start / after dialogs).
class _GoLast extends StatefulWidget {
  const _GoLast({this.onMount});
  final void Function(BuildContext context)? onMount;
  @override
  State<_GoLast> createState() => _GoLastState();
}

class _GoLastState extends State<_GoLast> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onMount?.call(context);
      final last = context.read<SettingsStore>().lastActivePath;
      final target =
          (last == '/settings' ||
              last.startsWith('/invite/') ||
              last.startsWith('/bot/'))
          ? '/app'
          : last;
      context.go(context.href(target));
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class PwaRedirect extends StatelessWidget {
  const PwaRedirect({super.key});
  @override
  Widget build(BuildContext context) => const _GoLast();
}

class SettingsRedirect extends StatelessWidget {
  const SettingsRedirect({super.key});
  @override
  Widget build(BuildContext context) =>
      _GoLast(onMount: (c) => showSettings(c));
}

class InviteRedirect extends StatelessWidget {
  const InviteRedirect({super.key, required this.code});
  final String code;
  @override
  Widget build(BuildContext context) =>
      _GoLast(onMount: (c) => _showInvite(c, code));
}

class BotRedirect extends StatelessWidget {
  const BotRedirect({super.key, required this.code});
  final String code;
  @override
  Widget build(BuildContext context) =>
      _GoLast(onMount: (c) => _showBot(c, code));
}

Future<void> showInvitePrompt(BuildContext context, String code) =>
    _showInvite(context, code);

Future<void> _showInvite(BuildContext context, String code) async {
  final store = context.read<ClientStore>();
  try {
    final invite = await store.fetchInvite(code);
    if (!context.mounted) return;
    final name =
        (invite['server_name'] ?? invite['channel_name'] ?? 'this community')
            as String;
    final members = invite['member_count'];
    final joined =
        invite['type'] == 'Server' &&
        store.servers.containsKey(invite['server_id']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text("You've been invited to join"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconAvatar(
              url: store.api.fileUrl(
                'icons',
                (invite['server_icon'] ?? invite['channel_icon']) as Map?,
                width: 128,
              ),
              name: name,
              size: 64,
            ),
            const SizedBox(height: 12),
            Text(
              name,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            if (members != null) Text('$members members'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(joined ? 'Open' : 'Join'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    if (joined) {
      context.goPath('/server/${invite['server_id']}');
      return;
    }
    final res = await store.joinInvite(code);
    if (!context.mounted) return;
    final server = res['server'] as Map?;
    if (server != null) {
      store.servers[server['_id']] = server.cast<String, dynamic>();
      for (final c in (res['channels'] as List? ?? [])) {
        store.channels[c['_id']] = (c as Map).cast<String, dynamic>();
      }
      context.goPath('/server/${server['_id']}');
    } else if (res['channel'] != null) {
      final ch = (res['channel'] as Map).cast<String, dynamic>();
      store.channels[ch['_id']] = ch;
      context.goPath('/channel/${ch['_id']}');
    }
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e));
  }
}

Future<void> showBotPrompt(BuildContext context, String id) =>
    _showBot(context, id);

Future<void> _showBot(BuildContext context, String id) async {
  final store = context.read<ClientStore>();
  try {
    final bot = ((await store.api.get('/bots/$id/invite')) as Map)
        .cast<String, dynamic>();
    if (!context.mounted) return;
    // The backend gates bot invites on ManageServer, not ownership — the
    // picker must offer exactly the servers the invite can succeed on.
    final mine = store.serverList
        .where(
          (s) => store.canInServer(s['_id'] as String, Perm.manageServer),
        )
        .toList();
    String? picked = mine.isEmpty ? null : mine.first['_id'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('Add ${bot['username']}'),
          content: mine.isEmpty
              ? const Text('You do not own any servers to add this bot to.')
              : DropdownButton<String>(
                  isExpanded: true,
                  value: picked,
                  items: [
                    for (final s in mine)
                      DropdownMenuItem(
                        value: s['_id'] as String,
                        child: Text(s['name'] as String),
                      ),
                  ],
                  onChanged: (v) => set(() => picked = v),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Cancel')),
            ),
            if (picked != null)
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(tr('Add')),
              ),
          ],
        ),
      ),
    );
    if (ok == true && picked != null) {
      await store.api.post('/bots/$id/invite', {'server': picked});
      if (context.mounted) showSnack(context, 'Bot added');
    }
  } catch (e) {
    if (context.mounted) showSnack(context, errorText(e));
  }
}

class DevelopmentPage extends StatelessWidget {
  const DevelopmentPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    return Column(
      children: [
        const PageHeader(icon: Icon(Icons.build), title: Text('Development')),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Host: ${store.host ?? dawnchatHost}'),
              Text('API: ${store.api.baseUrl}'),
              Text('WS: ${store.api.config?.ws}'),
              Text('User: ${store.userId}'),
              Text(
                'Servers: ${store.servers.length}  Channels: ${store.channels.length}  Users: ${store.users.length}',
              ),
            ],
          ),
        ),
      ],
    );
  }
}
