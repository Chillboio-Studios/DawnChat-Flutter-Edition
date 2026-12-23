import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';


class ContentModView extends StatefulWidget {
  const ContentModView({super.key});
  @override
  State<ContentModView> createState() => _ContentModViewState();
}

class _ContentModViewState extends State<ContentModView> {
  final _channel = TextEditingController();
  List<Map<String, dynamic>>? _messages;
  String? _channelName;
  bool _loading = false;
  String? _error;
  final Set<String> _selected = {};

  Future<void> _load() async {
    final id = _channel.text.trim();
    if (id.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
      _messages = null;
      _channelName = null;
      _selected.clear();
    });
    final api = context.read<ClientStore>().api;
    try {
      final ch = await api.get('/channels/$id') as Map;
      final msgs = await api.get(
        '/channels/$id/messages',
        query: {'limit': '50'},
      ) as List;
      if (mounted) {
        setState(() {
          _channelName = ch['name'] as String? ?? id;
          _messages = msgs
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = errorText(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _deleteOne(Map<String, dynamic> m) async {
    final channelId = _channel.text.trim();
    final id = '${m['_id'] ?? m['id']}';
    final confirmed = await confirmYesNo(
      context,
      title: tr('Delete this message?'),
      confirmLabel: tr('Delete'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await context.read<ClientStore>().api.delete(
        '/channels/$channelId/messages/$id',
      );
      if (mounted) {
        setState(() {
          _messages?.removeWhere((e) => '${e['_id'] ?? e['id']}' == id);
          _selected.remove(id);
        });
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _bulkDelete() async {
    final channelId = _channel.text.trim();
    final ids = _selected.toList();
    if (ids.isEmpty) return;
    final confirmed = await confirmYesNo(
      context,
      title: tr('Delete {n} message(s)?', {'n': ids.length}),
      body: tr(
        'Messages older than 7 days cannot be bulk-deleted; the request fails entirely in that case.',
      ),
      confirmLabel: tr('Delete'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await context.read<ClientStore>().api.delete(
        '/channels/$channelId/messages/bulk',
        body: {'ids': ids},
      );
      if (mounted) {
        setState(() {
          final gone = ids.toSet();
          _messages?.removeWhere((e) => gone.contains('${e['_id'] ?? e['id']}'));
          _selected.clear();
        });
        showSnack(context, tr('Messages deleted.'));
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final msgs = _messages;
    return AdminListScaffold(
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.md),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _channel,
                  decoration: InputDecoration(
                    labelText: tr('Channel ID'),
                    isDense: true,
                    border: const OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _load(),
                ),
              ),
              const SizedBox(width: Gap.sm),
              FilledButton(
                onPressed: _loading ? null : _load,
                child: Text(tr('Inspect')),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Text(_error!, style: TextStyle(color: context.cs.error)),
          ),
        if (_channelName != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Text(
              tr('Channel: {name}', {'name': _channelName!}),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        if (msgs != null && _selected.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('{n} selected', {'n': _selected.length}),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _selected.clear()),
                  child: Text(tr('Clear')),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(tr('Delete selected')),
                  style: FilledButton.styleFrom(
                    backgroundColor: context.cs.error,
                  ),
                  onPressed: _bulkDelete,
                ),
              ],
            ),
          ),
        if (msgs != null)
          for (final m in msgs.reversed)
            Builder(
              builder: (context) {
                final mid = '${m['_id'] ?? m['id']}';
                return ListTile(
                  dense: true,
                  leading: Checkbox(
                    value: _selected.contains(mid),
                    onChanged: (v) => setState(() {
                      if (v == true) {
                        _selected.add(mid);
                      } else {
                        _selected.remove(mid);
                      }
                    }),
                  ),
                  title: Text('${m['author']}'),
                  subtitle: Text(
                    '${m['content'] ?? ''}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        mid.substring(0, mid.length.clamp(0, 8)),
                        style: const TextStyle(fontSize: 11),
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.delete_outline,
                          size: 20,
                          color: context.cs.error,
                        ),
                        tooltip: tr('Delete message'),
                        onPressed: () => _deleteOne(m),
                      ),
                    ],
                  ),
                );
              },
            ),
        if (msgs != null && msgs.isEmpty)
          adminEmptyOrError(null, false, tr('No messages in this channel.')),
      ],
    );
  }
}

