import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';
import '../bot_dialog.dart';


class BotsView extends StatefulWidget {
  const BotsView({super.key});
  @override
  State<BotsView> createState() => _BotsViewState();
}

class _BotsViewState extends State<BotsView> {
  List<Map<String, dynamic>>? _bots;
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
        '/admin/bots',
        query: {
          'limit': '200',
          if (_q.isNotEmpty) 'q': _q,
        },
      ) as List;
      if (mounted) {
        setState(() {
          _bots = r
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _edit(Map<String, dynamic> bot) async {
    await showAdminBotDialog(context, bot, onChanged: _load);
  }

  @override
  Widget build(BuildContext context) {
    final bots = _bots;
    if (bots == null || _error != null) {
      return adminEmptyOrError(_error, bots == null, tr('No bots.'));
    }
    return AdminListScaffold(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: TextField(
            decoration: InputDecoration(
              labelText: tr('Search bots'),
              isDense: true,
            ),
            onSubmitted: (v) {
              setState(() => _q = v.trim());
              _load();
            },
          ),
        ),
        const SizedBox(height: Gap.sm),
        if (bots.isEmpty)
          Center(child: Text(tr('No bots.')))
        else
          for (final b in bots)
            ListTile(
              leading: const Icon(Icons.smart_toy_outlined, size: 20),
              title: Text(
                '${b['username']}#${b['discriminator']}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                'Owner: ${b['owner'] ?? '—'}\n${b['id']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: IconButton(
                icon: const Icon(Icons.edit_outlined, size: 20),
                tooltip: tr('Manage bot'),
                onPressed: () => _edit(b),
              ),
            ),
      ],
    );
  }


}

