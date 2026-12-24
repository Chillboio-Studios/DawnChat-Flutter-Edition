import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';
import '../server_dialog.dart';


class ServersView extends StatefulWidget {
  const ServersView({super.key});
  @override
  State<ServersView> createState() => _ServersViewState();
}

class _ServersViewState extends State<ServersView> {
  List<Map<String, dynamic>>? _servers;
  String? _error;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final store = context.read<ClientStore>();
      final r = await store.api.get(
        '/admin/servers',
        query: {
          'limit': '200',
          if (_q.isNotEmpty) 'q': _q,
        },
      ) as List;
      if (mounted) {
        setState(() {
          _servers = r
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _edit(Map<String, dynamic> server) async {
    await showAdminServerDialog(context, server, onChanged: _load);
  }

  @override
  Widget build(BuildContext context) {
    final servers = _servers;
    if (servers == null || _error != null) {
      return adminEmptyOrError(_error, servers == null, tr('No servers.'));
    }
    return AdminListScaffold(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: TextField(
            decoration: InputDecoration(
              labelText: tr('Search servers'),
              isDense: true,
            ),
            onSubmitted: (v) {
              setState(() => _q = v.trim());
              _load();
            },
          ),
        ),
        const SizedBox(height: Gap.sm),
        if (servers.isEmpty)
          Center(child: Text(tr('No servers.')))
        else
          for (final s in servers)
            ListTile(
              leading: const Icon(Icons.dns_outlined, size: 20),
              title: Text(
                s['name'] as String? ?? '',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '${s['id']}\n'
                '${s['channel_count'] ?? 0} channels · ${s['role_count'] ?? 0} roles'
                '${s['nsfw'] == true ? ' · NSFW' : ''}'
                '${s['discoverable'] == true ? ' · Discoverable' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: IconButton(
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: () => _edit(s),
              ),
            ),
      ],
    );
  }


}

