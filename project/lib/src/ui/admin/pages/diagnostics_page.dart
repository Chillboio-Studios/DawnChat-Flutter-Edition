import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../api/transport.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';


class DiagnosticsView extends StatefulWidget {
  const DiagnosticsView({super.key});
  @override
  State<DiagnosticsView> createState() => _DiagnosticsViewState();
}

class _DiagnosticsViewState extends State<DiagnosticsView> {
  final _results = <String, (String, int?)>{};
  bool _running = false;
  Map<String, dynamic>? _node;
  String? _nodeError;

  @override
  void initState() {
    super.initState();
    _loadNode();
  }

  Future<void> _loadNode() async {
    try {
      final r = await context.read<ClientStore>().api.get('/admin/diagnostics')
          as Map;
      if (mounted) {
        setState(() {
          _node = r.cast<String, dynamic>();
          _nodeError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _nodeError = errorText(e));
    }
  }

  Future<void> _check(String name, String url) async {
    final sw = Stopwatch()..start();
    try {
      final res = await sendRequest('GET', url)
          .timeout(const Duration(seconds: 8));
      sw.stop();
      _results[name] = ('HTTP ${res.status}', sw.elapsedMilliseconds);
    } catch (e) {
      sw.stop();
      _results[name] = ('${e.runtimeType}', sw.elapsedMilliseconds);
    }
  }

  Future<void> _run() async {
    setState(() => _running = true);
    _results.clear();
    final api = context.read<ClientStore>().api;
    final ws = api.config?.ws ?? '';
    final targets = <String, String>{
      'API': '${api.baseUrl}/',
      if (ws.isNotEmpty) 'WebSocket': ws,
      if (api.config?.filesUrl.isNotEmpty ?? false)
        'Files': '${api.config!.filesUrl}/',
    };
    await Future.wait([for (final e in targets.entries) _check(e.key, e.value)]);
    if (mounted) setState(() => _running = false);
  }

  Widget _nodeRow(String label, bool ok, int ms, String? error) => ListTile(
    dense: true,
    leading: Icon(
      ok ? Icons.check_circle_outline : Icons.error_outline,
      size: 20,
      color: ok ? Colors.green : context.cs.error,
    ),
    title: Text(label),
    subtitle: error == null ? null : Text(error),
    trailing: Text('${ms}ms'),
  );

  @override
  Widget build(BuildContext context) {
    final node = _node;
    return AdminListScaffold(
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Server node'),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              if (node == null && _nodeError == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: Gap.sm),
                  child: LinearProgressIndicator(),
                ),
              if (_nodeError != null)
                Text(
                  _nodeError!,
                  style: TextStyle(color: context.cs.error, fontSize: 12),
                ),
              if (node != null) ...[
                _nodeRow(
                  'MongoDB',
                  node['mongo_ok'] == true,
                  (node['mongo_latency_ms'] as num?)?.toInt() ?? 0,
                  node['mongo_error'] as String?,
                ),
                _nodeRow(
                  'Redis',
                  node['redis_ok'] == true,
                  (node['redis_latency_ms'] as num?)?.toInt() ?? 0,
                  node['redis_error'] as String?,
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.schema_outlined, size: 20),
                  title: Text(tr('Schema version')),
                  trailing: Text('${node['scheme_version'] ?? 0}'),
                ),
              ],
              const SizedBox(height: Gap.md),
              Text(
                tr('Check connectivity to platform services.'),
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: Gap.md),
              FilledButton.icon(
                onPressed: _running ? null : _run,
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.network_check, size: 18),
                label: Text(tr('Run diagnostics')),
              ),
              const SizedBox(height: Gap.md),
              for (final e in _results.entries)
                ListTile(
                  dense: true,
                  leading: Icon(
                    e.value.$1.startsWith('HTTP 2')
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    size: 20,
                    color: e.value.$1.startsWith('HTTP 2')
                        ? Colors.green
                        : context.cs.error,
                  ),
                  title: Text(e.key),
                  subtitle: Text(e.value.$1),
                  trailing: Text('${e.value.$2 ?? 0}ms'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
