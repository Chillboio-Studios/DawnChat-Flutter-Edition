import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../../modals/app_dialog.dart';
import '../admin_base.dart';

/// Discover directory review queue — staff-facing counterpart of the public
/// `/discover` directory. Lists discovery applications and lets reviewers
/// approve, deny or remove them, plus curate the presentation metadata
/// (tags, activity level, featured-new flag) the directory sorts by.
class DiscoverView extends StatefulWidget {
  const DiscoverView({super.key});
  @override
  State<DiscoverView> createState() => _DiscoverViewState();
}

class _DiscoverViewState extends State<DiscoverView> {
  static const _statuses = [
    'pending',
    'under_review',
    'approved',
    'denied',
    'removed',
  ];

  List<Map<String, dynamic>>? _requests;
  String? _error;
  String _status = 'pending';
  String _type = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r =
          await context.read<ClientStore>().api.get(
                '/admin/discover/requests',
                query: {
                  'limit': '200',
                  if (_type.isNotEmpty) 'type': _type,
                  if (_status.isNotEmpty) 'status': _status,
                },
              )
              as Map;
      if (!mounted) return;
      setState(() {
        _requests = [
          for (final row in (r['requests'] as List? ?? const []))
            (row as Map).cast<String, dynamic>(),
        ];
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _patch(
    Map<String, dynamic> request,
    Map<String, dynamic> body,
  ) async {
    try {
      await context.read<ClientStore>().api.patch(
        '/admin/discover/requests/${request['type']}/${request['id']}',
        body,
      );
      _load();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _decide(
    Map<String, dynamic> request,
    String status, {
    required bool reason,
  }) async {
    final ctrl = TextEditingController();
    var confirmed = false;
    final entity = request['entity'] as Map? ?? const {};
    final name =
        entity['name'] as String? ?? entity['username'] as String? ?? '';
    await showAppDialog<void>(
      context,
      title: tr(
        status == 'approved'
            ? 'Approve application'
            : status == 'denied'
            ? 'Deny application'
            : 'Remove from Discover',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status == 'approved'
                ? tr(
                    '“{name}” will appear in the public Discover directory.',
                    {'name': name},
                  )
                : tr(
                    'The applicant can see this reason in their server settings.',
                    {'name': name},
                  ),
          ),
          if (reason) ...[
            const SizedBox(height: Gap.sm),
            TextField(
              controller: ctrl,
              decoration: InputDecoration(
                labelText: tr('Reason (optional)'),
                isDense: true,
              ),
              maxLines: 3,
            ),
          ],
        ],
      ),
      actions: [
        DlgAction(tr('Cancel')),
        DlgAction(
          tr(
            status == 'approved'
                ? 'Approve'
                : status == 'denied'
                ? 'Deny'
                : 'Remove',
          ),
          destructive: status != 'approved',
          onPressed: () async {
            confirmed = true;
            return true;
          },
        ),
      ],
    );
    if (!confirmed || !mounted) return;
    await _patch(request, {
      'status': status,
      if (reason && ctrl.text.trim().isNotEmpty) 'reason': ctrl.text.trim(),
    });
  }

  Future<void> _curate(Map<String, dynamic> request) async {
    final tags = TextEditingController(
      text: (request['tags'] as List? ?? const []).join(', '),
    );
    var activity = request['activity'] as String? ?? 'no';
    var featuredNew = request['featured_new'] == true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr('Curate directory listing')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: tags,
                  decoration: InputDecoration(
                    labelText: tr('Tags (comma separated, max 12)'),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: Gap.sm),
                DropdownButtonFormField<String>(
                  initialValue: activity,
                  decoration: InputDecoration(
                    labelText: tr('Activity level'),
                    isDense: true,
                  ),
                  items: [
                    for (final level in ['high', 'medium', 'low', 'no'])
                      DropdownMenuItem(value: level, child: Text(tr(level))),
                  ],
                  onChanged: (v) => set(() => activity = v ?? 'no'),
                ),
                SwitchListTile(
                  value: featuredNew,
                  onChanged: (v) => set(() => featuredNew = v),
                  title: Text(tr('Featured as new')),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    await _patch(request, {
      'tags': [
        for (final piece in tags.text.split(','))
          if (piece.trim().isNotEmpty) piece.trim(),
      ],
      'activity': activity,
      'featured_new': featuredNew,
    });
  }

  Color _statusColor(String status) {
    final cs = context.cs;
    return switch (status) {
      'approved' => cs.primary,
      'denied' => cs.error,
      'removed' => cs.error,
      'under_review' => cs.tertiary,
      _ => cs.onSurfaceVariant,
    };
  }

  @override
  Widget build(BuildContext context) {
    final requests = _requests;
    if (requests == null || _error != null) {
      return adminEmptyOrError(_error, requests == null, tr('No applications.'));
    }
    return AdminListScaffold(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: '', label: Text(tr('All'))),
                  ButtonSegment(
                    value: 'server',
                    label: Text(tr('Servers')),
                  ),
                  ButtonSegment(value: 'bot', label: Text(tr('Bots'))),
                ],
                selected: {_type},
                onSelectionChanged: (s) {
                  setState(() => _type = s.first);
                  _load();
                },
              ),
              for (final status in _statuses)
                FilterChip(
                  label: Text(tr(status)),
                  selected: _status == status,
                  onSelected: (selected) {
                    setState(() => _status = selected ? status : '');
                    _load();
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: Gap.sm),
        if (requests.isEmpty)
          Center(child: Text(tr('No applications in this state.')))
        else
          for (final request in requests)
            _DiscoverRequestTile(
              request: request,
              statusColor: _statusColor(request['status'] as String? ?? ''),
              onCurate: () => _curate(request),
              onDecide: (status, reason) => _decide(request, status, reason: reason),
            ),
      ],
    );
  }
}

class _DiscoverRequestTile extends StatelessWidget {
  const _DiscoverRequestTile({
    required this.request,
    required this.statusColor,
    required this.onCurate,
    required this.onDecide,
  });

  final Map<String, dynamic> request;
  final Color statusColor;
  final VoidCallback onCurate;
  final void Function(String status, bool reason) onDecide;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final entity = (request['entity'] as Map? ?? const {}).cast();
    final type = request['type'] as String? ?? '';
    final status = request['status'] as String? ?? '';
    final name = type == 'server'
        ? entity['name'] as String? ?? '?'
        : entity['username'] as String? ?? '?';
    final description = entity['description'] as String? ?? '';
    final tags = [
      for (final tag in (request['tags'] as List? ?? const [])) '#$tag',
    ].join(' ');
    final requested = request['requested_at'] as String? ?? '';
    final pending = status == 'pending' || status == 'under_review';

    return ListTile(
      leading: Icon(
        type == 'server' ? Icons.dns_outlined : Icons.smart_toy_outlined,
        size: 20,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            tr(status),
            style: TextStyle(
              color: statusColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      subtitle: Text(
        '${request['id']}\n'
        '${description.isEmpty ? tr('No description') : description}'
        '${tags.isEmpty ? '' : '\n$tags'}'
        '${requested.isEmpty ? '' : '\n${tr('Applied')} $requested'}',
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pending) ...[
            IconButton(
              tooltip: tr('Approve'),
              icon: Icon(Icons.check_circle_outline, color: cs.primary, size: 20),
              onPressed: () => onDecide('approved', false),
            ),
            IconButton(
              tooltip: tr('Deny'),
              icon: Icon(Icons.cancel_outlined, color: cs.error, size: 20),
              onPressed: () => onDecide('denied', true),
            ),
          ],
          if (status == 'approved')
            IconButton(
              tooltip: tr('Remove from Discover'),
              icon: Icon(Icons.remove_circle_outline, color: cs.error, size: 20),
              onPressed: () => onDecide('removed', true),
            ),
          IconButton(
            tooltip: tr('Curate listing'),
            icon: const Icon(Icons.edit_outlined, size: 20),
            onPressed: onCurate,
          ),
        ],
      ),
    );
  }
}
