import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../router.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';
import '../helpdesk_models.dart';

/// Safety reports queue with split master-detail inspection and direct
/// Helpdesk ticket integration.
class ReportsView extends StatefulWidget {
  const ReportsView({super.key, this.focusReportId});
  final String? focusReportId;

  @override
  State<ReportsView> createState() => ReportsViewState();
}

class ReportsViewState extends State<ReportsView> {
  String _status = 'Created';
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  List<Map<String, dynamic>>? _reports;
  String? _error;
  bool _loading = true;
  bool _saving = false;

  String? _selectedId;
  String? _pendingFocusId;

  @override
  void initState() {
    super.initState();
    _pendingFocusId = widget.focusReportId;
    if (_pendingFocusId != null && _pendingFocusId!.isNotEmpty) {
      _status = '';
    }
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = _reports == null);
    try {
      final res = await context.read<ClientStore>().api.get(
        '/admin/reports',
        // limit=0 is the backend's unlimited sentinel: a bounded window
        // silently drops older open work out of every status queue.
        query: {'limit': '0'},
      ) as List;
      final list = res
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
      if (!mounted) return;
      setState(() {
        _reports = list;
        _error = null;
        _loading = false;
      });

      if (_pendingFocusId != null && _pendingFocusId!.isNotEmpty) {
        final target = _pendingFocusId!;
        _pendingFocusId = null;
        final match = list.where((r) => '${r['id']}' == target);
        if (match.isNotEmpty) {
          _selectReport(match.first);
          return;
        }
      }

      if (_selectedId != null) {
        final match = list.where((r) => '${r['id']}' == _selectedId);
        if (match.isNotEmpty) {
          _selectReport(match.first);
          return;
        }
      }

      if (MediaQuery.sizeOf(context).width >= 820 && list.isNotEmpty) {
        final visible = _filteredReports(list);
        if (visible.isNotEmpty) {
          _selectReport(visible.first);
        } else {
          setState(() => _status = '');
          _selectReport(list.first);
        }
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

  void _selectReport(Map<String, dynamic> r) {
    setState(() {
      _selectedId = '${r['id']}';
      _notesCtrl.text = '${r['notes'] ?? ''}';
    });
  }

  List<Map<String, dynamic>> _filteredReports(
    List<Map<String, dynamic>> source,
  ) {
    final q = _searchCtrl.text.trim().toLowerCase();
    return source.where((r) {
      if (_status.isNotEmpty && '${r['status']}' != _status) return false;
      if (q.isNotEmpty) {
        final hay = [
          r['id'],
          r['author_id'],
          r['additional_context'],
          r['notes'],
          r['content'],
        ].whereType<Object>().join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _updateReport(
    Map<String, dynamic> r, {
    required bool reject,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await context.read<ClientStore>().api.patch('/admin/reports/${r['id']}', {
        'action': reject ? 'reject' : 'resolve',
        'notes': _notesCtrl.text.trim(),
        if (reject) 'rejection_reason': _notesCtrl.text.trim(),
      });
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, tr(reject ? 'Report rejected.' : 'Report resolved.'));
      }
      await _load();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, errorText(e));
      }
    }
  }

  /// Opens the linked Helpdesk ticket if one exists; otherwise creates one
  /// and jumps straight into the Zammad-style Helpdesk workspace.
  Future<void> _openInHelpdesk(Map<String, dynamic> r) async {
    final api = context.read<ClientStore>().api;
    final rid = '${r['id']}';
    try {
      final tickets = await api.get(
        '/admin/tickets',
        query: {'report_id': rid, 'limit': '5'},
      ) as List;
      if (!mounted) return;
      if (tickets.isNotEmpty) {
        final tid = '${(tickets.first as Map)['_id']}';
        context.goPath('/admin?s=tickets&tid=$tid');
        return;
      }
      final content = (r['content'] as Map?)?.cast<String, dynamic>();
      final reason = '${content?['report_reason'] ?? 'Safety Report'}';
      final created = await api.post('/admin/tickets', {
        'user_id': r['author_id'],
        'report_id': rid,
        'subject': 'Report: $reason ($rid)',
        'message': '${r['additional_context'] ?? 'Report investigation'}',
      }) as Map;
      if (!mounted) return;
      context.goPath('/admin?s=tickets&tid=${created['_id']}');
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final all = _reports ?? const <Map<String, dynamic>>[];
    final visible = _filteredReports(all);
    final selected = _selectedId == null
        ? null
        : all.cast<Map<String, dynamic>?>().firstWhere(
            (r) => '${r?['id']}' == _selectedId,
            orElse: () => null,
          );

    int countStatus(String st) =>
        st.isEmpty ? all.length : all.where((r) => '${r['status']}' == st).length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final split = constraints.maxWidth >= 820;
        if (!split) {
          if (selected != null) {
            return _buildDetailPane(cs, selected, showBack: true);
          }
          return _buildListPane(cs, visible, countStatus, split: false);
        }
        return Row(
          children: [
            SizedBox(
              width: 360,
              child: _buildListPane(cs, visible, countStatus, split: true),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: selected == null
                  ? Center(
                      child: Text(
                        tr('Select a safety report to review.'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    )
                  : _buildDetailPane(cs, selected, showBack: false),
            ),
          ],
        );
      },
    );
  }

  Widget _buildListPane(
    ColorScheme cs,
    List<Map<String, dynamic>> visible,
    int Function(String) countStatus, {
    required bool split,
  }) {
    return Container(
      color: cs.surfaceContainerLowest,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.md, Gap.md, Gap.sm, Gap.sm),
            child: Row(
              children: [
                Icon(Icons.flag_outlined, size: 20, color: cs.error),
                const SizedBox(width: Gap.xs),
                Expanded(
                  child: Text(
                    tr('Safety Reports'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Refresh'),
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: _load,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: tr('Search reports...'),
                prefixIcon: const Icon(Icons.search, size: 16),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                filled: true,
                fillColor: cs.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(Radii.md),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: Gap.sm),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Row(
              children: [
                for (final s in [
                  ('Created', 'Open'),
                  ('Resolved', 'Resolved'),
                  ('Rejected', 'Rejected'),
                  ('', 'All'),
                ]) ...[
                  FilterChip(
                    label: Text('${tr(s.$2)} (${countStatus(s.$1)})'),
                    selected: _status == s.$1,
                    onSelected: (_) => setState(() => _status = s.$1),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: Gap.xs),
          const Divider(height: 1),
          Expanded(
            child: _error != null
                ? adminEmptyOrError(_error, false, '')
                : _loading
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                ? adminEmptyOrError(null, false, tr('No reports.'))
                : ListView.separated(
                    padding: const EdgeInsets.all(Gap.sm),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final r = visible[i];
                      final isSelected =
                          split && '${r['id']}' == _selectedId;
                      final stMeta = reportStatusMeta('${r['status']}', cs);
                      final content =
                          (r['content'] as Map?)?.cast<String, dynamic>();
                      final reason =
                          '${content?['report_reason'] ?? tr('Safety Report')}';
                      final targetType = '${content?['type'] ?? ''}';
                      return Material(
                        color: isSelected ? cs.secondaryContainer : cs.surface,
                        borderRadius: BorderRadius.circular(Radii.md),
                        child: InkWell(
                          onTap: () => _selectReport(r),
                          borderRadius: BorderRadius.circular(Radii.md),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(Radii.md),
                              border: Border.all(
                                color: isSelected
                                    ? cs.primary
                                    : cs.outlineVariant.withValues(alpha: 0.55),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        reason,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    AdminStatusPill(
                                      label: stMeta.label,
                                      color: stMeta.color,
                                      compact: true,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$targetType • ${r['author_id']}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if ('${r['additional_context'] ?? ''}'
                                    .trim()
                                    .isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    '${r['additional_context']}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: cs.onSurface,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailPane(
    ColorScheme cs,
    Map<String, dynamic> r, {
    required bool showBack,
  }) {
    final canManage =
        context.watch<ClientStore>().canAdmin(ClientStore.adminManageReports);
    final stMeta = reportStatusMeta('${r['status']}', cs);
    final content = (r['content'] as Map?)?.cast<String, dynamic>();
    final reason = '${content?['report_reason'] ?? tr('Safety Report')}';
    final targetType = '${content?['type'] ?? ''}';
    final targetId = '${content?['id'] ?? ''}';

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, Gap.sm),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
          child: Row(
            children: [
              if (showBack) ...[
                IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => setState(() => _selectedId = null),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      reason,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        AdminStatusPill(
                          label: stMeta.label,
                          color: stMeta.color,
                          icon: stMeta.icon,
                          compact: true,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'ID: ${r['id']}',
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: cs.outline,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (canManage)
                FilledButton.icon(
                  onPressed: () => _openInHelpdesk(r),
                  icon: const Icon(Icons.support_agent_outlined, size: 17),
                  label: Text(tr('Open in Helpdesk')),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(Gap.md),
            children: [
              Container(
                padding: const EdgeInsets.all(Gap.md),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(Radii.lg),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kv(cs, 'Reporter', '${r['author_id']}'),
                    if (targetType.isNotEmpty)
                      _kv(cs, 'Target', '$targetType ($targetId)'),
                    if (r['status_detail'] != null)
                      _kv(cs, 'Status Detail', '${r['status_detail']}'),
                  ],
                ),
              ),
              if ('${r['additional_context'] ?? ''}'.trim().isNotEmpty) ...[
                const SizedBox(height: Gap.md),
                Text(
                  tr('Additional Context'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: Gap.xs),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(Gap.md),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(Radii.md),
                  ),
                  child: SelectableText(
                    '${r['additional_context']}',
                    style: const TextStyle(fontSize: 14, height: 1.45),
                  ),
                ),
              ],
              if (content != null) ...[
                const SizedBox(height: Gap.md),
                Text(
                  tr('Reported Content Payload'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: Gap.xs),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(Gap.md),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(Radii.md),
                  ),
                  child: SelectableText(
                    formatSnapshotPreview(content),
                    style: const TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
              if (canManage) ...[
                const SizedBox(height: Gap.lg),
                TextField(
                  controller: _notesCtrl,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 2000,
                  decoration: InputDecoration(
                    labelText: tr('Internal staff notes / rejection reason'),
                    alignLabelWithHint: true,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: Gap.sm),
                Wrap(
                  spacing: Gap.sm,
                  runSpacing: Gap.sm,
                  children: [
                    FilledButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _updateReport(r, reject: false),
                      icon: const Icon(Icons.check_circle_outline, size: 17),
                      label: Text(tr('Resolve Report')),
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _updateReport(r, reject: true),
                      icon: const Icon(Icons.cancel_outlined, size: 17),
                      label: Text(tr('Reject Report')),
                    ),
                    TextButton.icon(
                      onPressed: () => context.goPath(
                        '/admin?s=users&uid=${r['author_id']}',
                      ),
                      icon: const Icon(Icons.person_search_outlined, size: 17),
                      label: Text(tr('Inspect Reporter')),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _kv(ColorScheme cs, String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(
            tr(k),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(v, style: const TextStyle(fontSize: 13)),
        ),
      ],
    ),
  );
}
