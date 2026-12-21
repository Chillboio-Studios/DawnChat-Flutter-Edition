import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../router.dart';
import '../../../theme/tokens.dart';
import '../../modals/app_dialog.dart';
import '../../widgets.dart';
import '../admin_base.dart';
import '../helpdesk_models.dart';

/// Zammad-style 3-pane Helpdesk for support & safety report tickets.
///
/// Layout:
/// - Wide (>= 1100px): Queue Pane | Conversation & Evidence Workspace | Inspector Sidebar
/// - Medium (720–1099px): Queue Pane | Workspace (Inspector opens in a sheet)
/// - Narrow (< 720px): Queue Pane OR selected Ticket Workspace
class TicketsView extends StatefulWidget {
  const TicketsView({super.key, this.focusTicketId});
  final String? focusTicketId;

  @override
  State<TicketsView> createState() => TicketsViewState();
}

class TicketsViewState extends State<TicketsView> {
  TicketQueue _queue = TicketQueue.open;
  String _priorityFilter = '';
  final TextEditingController _searchCtrl = TextEditingController();

  List<Map<String, dynamic>>? _tickets;
  List<Map<String, dynamic>> _staff = const [];
  String? _error;
  bool _loadingList = true;

  String? _selectedId;
  Map<String, dynamic>? _activeTicket;
  bool _loadingDetail = false;
  bool _saving = false;
  bool _showInspector = true;
  bool _showSnapshots = false;

  // Draft inspector + composer state for the active ticket.
  String _draftStatus = 'open';
  String _draftPriority = 'normal';
  String _draftAssignedTo = '';
  bool _internalMode = false;
  bool _editingSubject = false;
  final TextEditingController _subjectCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();
  final TextEditingController _replyCtrl = TextEditingController();
  final ScrollController _threadScroll = ScrollController();

  String? _pendingFocusId;

  @override
  void initState() {
    super.initState();
    _pendingFocusId = widget.focusTicketId;
    if (_pendingFocusId != null && _pendingFocusId!.isNotEmpty) {
      _queue = TicketQueue.all;
    }
    _load();
    _loadStaff();
  }

  @override
  void didUpdateWidget(covariant TicketsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusTicketId != null &&
        widget.focusTicketId != oldWidget.focusTicketId &&
        widget.focusTicketId != _selectedId) {
      _selectTicketById(widget.focusTicketId!);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _subjectCtrl.dispose();
    _notesCtrl.dispose();
    _replyCtrl.dispose();
    _threadScroll.dispose();
    super.dispose();
  }

  Future<void> _loadStaff() async {
    final store = context.read<ClientStore>();
    if (!store.canAdmin(ClientStore.adminViewUsers)) return;
    try {
      final res = await store.api.get(
        '/admin/users',
        query: {'staff': 'true', 'limit': '100'},
      ) as List;
      if (mounted) {
        setState(() {
          _staff = res
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
        });
      }
    } catch (_) {
      // Optional staff dropdown enhancement; ignore quietly if forbidden.
    }
  }

  Future<void> _load({bool preserveSelection = true}) async {
    setState(() => _loadingList = _tickets == null);
    try {
      final res = await context.read<ClientStore>().api.get(
        '/admin/tickets',
        // limit=0 is uncapped server-side: a bounded window silently drops
        // older open tickets out of every queue.
        query: {'limit': '0'},
      ) as List;
      final list = res
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
      if (!mounted) return;

      setState(() {
        _tickets = list;
        _error = null;
        _loadingList = false;
      });

      if (_pendingFocusId != null && _pendingFocusId!.isNotEmpty) {
        final target = _pendingFocusId!;
        _pendingFocusId = null;
        await _selectTicketById(target);
        return;
      }

      if (preserveSelection && _selectedId != null) {
        return;
      }

      // Auto-select the first visible ticket on desktop for an instant Zammad feel.
      if (mounted && MediaQuery.sizeOf(context).width >= 720) {
        final store = context.read<ClientStore>();
        final visible = filterHelpdeskTickets(
          list,
          queue: _queue,
          currentUserId: store.userId,
          priority: _priorityFilter,
          query: _searchCtrl.text,
        );
        if (visible.isNotEmpty) {
          await _selectTicketById('${visible.first['_id']}');
        } else if (list.isNotEmpty && _queue == TicketQueue.open) {
          // If Open queue is empty, switch to All so staff don't see a blank screen.
          setState(() => _queue = TicketQueue.all);
          await _selectTicketById('${list.first['_id']}');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = errorText(e);
          _loadingList = false;
        });
      }
    }
  }

  Future<void> _selectTicketById(String id) async {
    setState(() {
      _selectedId = id;
      _loadingDetail = true;
      _editingSubject = false;
      _showSnapshots = false;
      // An unsent reply/note belongs to the previous ticket — never carry it
      // into the next one where it would be posted to the wrong record.
      _replyCtrl.clear();
    });
    final store = context.read<ClientStore>();
    try {
      final raw = await store.api.get('/admin/tickets/$id') as Map;
      final full = raw.cast<String, dynamic>();
      if (!mounted || _selectedId != id) return;
      _applyActiveTicket(full);
    } catch (e) {
      if (mounted) {
        setState(() => _loadingDetail = false);
        showSnack(context, errorText(e));
      }
    }
  }

  void _applyActiveTicket(Map<String, dynamic> full) {
    // When this apply is a refresh of the ticket already on screen (a partial
    // save or background reload), unsaved scratchpad/subject edits must
    // survive — overwriting them discards work the agent never chose to lose.
    final prev = _activeTicket;
    final sameTicket = prev != null && '${prev['_id']}' == '${full['_id']}';
    final newSubject = '${full['subject'] ?? ''}';
    final newNotes = '${full['staff_notes'] ?? ''}';
    final prevNotes = prev == null ? '' : '${prev['staff_notes'] ?? ''}';
    final prevSubject = prev == null ? '' : '${prev['subject'] ?? ''}';
    final notesEdited = sameTicket && _notesCtrl.text != prevNotes;
    final subjectEdited = sameTicket && _subjectCtrl.text != prevSubject;
    setState(() {
      _activeTicket = full;
      _loadingDetail = false;
      _draftStatus = '${full['status'] ?? 'open'}';
      _draftPriority = '${full['priority'] ?? 'normal'}';
      _draftAssignedTo = '${full['assigned_to'] ?? ''}';
      if (!subjectEdited) _subjectCtrl.text = newSubject;
      if (!notesEdited) _notesCtrl.text = newNotes;
      if (!sameTicket || _subjectCtrl.text == newSubject) {
        _editingSubject = false;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_threadScroll.hasClients) {
        _threadScroll.jumpTo(_threadScroll.position.maxScrollExtent);
      }
    });
  }

  /// Only the properties the agent actually changed — replying or saving one
  /// field must never reassert stale copies of the others (a concurrent
  /// reassignment would otherwise be silently reverted).
  Map<String, dynamic> _changedProps() {
    final t = _activeTicket;
    if (t == null) return const {};
    final out = <String, dynamic>{};
    if (_draftStatus != '${t['status'] ?? 'open'}') out['status'] = _draftStatus;
    if (_draftPriority != '${t['priority'] ?? 'normal'}') {
      out['priority'] = _draftPriority;
    }
    if (_draftAssignedTo != '${t['assigned_to'] ?? ''}') {
      out['assigned_to'] = _draftAssignedTo;
    }
    if (_subjectCtrl.text.trim() != '${t['subject'] ?? ''}'.trim()) {
      out['subject'] = _subjectCtrl.text.trim();
    }
    if (_notesCtrl.text != '${t['staff_notes'] ?? ''}') {
      out['staff_notes'] = _notesCtrl.text;
    }
    return out;
  }

  bool get _hasPropertyChanges {
    final t = _activeTicket;
    if (t == null) return false;
    return _draftStatus != '${t['status'] ?? 'open'}' ||
        _draftPriority != '${t['priority'] ?? 'normal'}' ||
        _draftAssignedTo != '${t['assigned_to'] ?? ''}' ||
        _subjectCtrl.text.trim() != '${t['subject'] ?? ''}'.trim() ||
        _notesCtrl.text != '${t['staff_notes'] ?? ''}';
  }

  Future<void> _patchActive(
    Map<String, dynamic> body, {
    String? toast,
    bool clearReply = false,
  }) async {
    final id = _selectedId;
    // Writes are disabled while the workspace is switching tickets: the
    // visible fields still describe the previous ticket, so saving now
    // would push them onto the wrong record.
    if (id == null || _saving || _loadingDetail) return;
    setState(() => _saving = true);
    try {
      final updated = await context.read<ClientStore>().api.patch(
        '/admin/tickets/$id',
        body,
      ) as Map;
      if (!mounted) return;
      if (_selectedId != id) {
        // The agent switched tickets mid-save — discard the response instead
        // of restoring the previous ticket's workspace over the new one.
        setState(() => _saving = false);
        return;
      }
      final full = updated.cast<String, dynamic>();
      // Preserve embedded report/snapshots if PATCH response omitted them.
      if (full['report'] == null && _activeTicket?['report'] != null) {
        full['report'] = _activeTicket!['report'];
      }
      if (full['snapshots'] == null && _activeTicket?['snapshots'] != null) {
        full['snapshots'] = _activeTicket!['snapshots'];
      }
      if (clearReply) _replyCtrl.clear();
      _applyActiveTicket(full);
      setState(() => _saving = false);
      if (toast != null) showSnack(context, tr(toast));
      await _load(preserveSelection: true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, errorText(e));
      }
    }
  }

  Future<void> _sendReply({String? overrideStatus}) async {
    final text = _replyCtrl.text.trim();
    if (text.isEmpty && overrideStatus == null && !_hasPropertyChanges) return;
    final body = <String, dynamic>{
      ..._changedProps(),
      'status': ?overrideStatus,
      if (text.isNotEmpty) 'message': text,
      if (text.isNotEmpty && _internalMode) 'internal': true,
    };
    await _patchActive(
      body,
      clearReply: text.isNotEmpty,
      toast: text.isNotEmpty
          ? (_internalMode ? 'Internal note added.' : 'Reply sent.')
          : 'Ticket updated.',
    );
  }

  Future<void> _assignToMe() async {
    final me = context.read<ClientStore>().userId;
    if (me == null || me.isEmpty) return;
    setState(() => _draftAssignedTo = me);
    await _patchActive(
      {'assigned_to': me, if (_draftStatus == 'open') 'status': 'in_progress'},
      toast: 'Ticket assigned to you.',
    );
  }

  Future<void> _resolveLinkedReport(
    Map<String, dynamic> report, {
    required bool reject,
  }) async {
    final rid = '${report['id'] ?? ''}';
    if (rid.isEmpty) return;
    String? reason;
    if (reject) {
      reason = await promptText(
        context,
        tr('Rejection reason'),
        label: tr('Reason'),
      );
      if (reason == null || !mounted) return;
    }
    try {
      await context.read<ClientStore>().api.patch('/admin/reports/$rid', {
        'action': reject ? 'reject' : 'resolve',
        if (reason != null && reason.trim().isNotEmpty) ...{
          'notes': reason.trim(),
          'rejection_reason': reason.trim(),
        },
      });
      if (mounted) {
        showSnack(context, tr(reject ? 'Report rejected.' : 'Report resolved.'));
        if (_selectedId != null) await _selectTicketById(_selectedId!);
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _createTicketDialog() async {
    final userCtrl = TextEditingController();
    final subjectCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    final reportCtrl = TextEditingController();
    var priority = 'normal';

    final created = await showAppDialog<bool>(
      context,
      title: tr('New Helpdesk Ticket'),
      maxWidth: 520,
      content: StatefulBuilder(
        builder: (ctx, setDlg) => SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: userCtrl,
                decoration: InputDecoration(
                  labelText: tr('User ID'),
                  hintText: '01J...',
                ),
              ),
              const SizedBox(height: Gap.sm),
              TextField(
                controller: subjectCtrl,
                maxLength: 200,
                decoration: InputDecoration(labelText: tr('Subject')),
              ),
              const SizedBox(height: Gap.xs),
              Wrap(
                spacing: 6,
                children: [
                  for (final p in ['low', 'normal', 'high', 'urgent'])
                    ChoiceChip(
                      label: Text(tr(p)),
                      selected: priority == p,
                      onSelected: (_) => setDlg(() => priority = p),
                    ),
                ],
              ),
              const SizedBox(height: Gap.sm),
              TextField(
                controller: msgCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: tr('Initial message'),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: Gap.sm),
              TextField(
                controller: reportCtrl,
                decoration: InputDecoration(
                  labelText: tr('Linked Report ID (optional)'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        DlgAction(tr('Cancel')),
        DlgAction(
          tr('Create'),
          onPressed: () async {
            if (userCtrl.text.trim().isEmpty ||
                subjectCtrl.text.trim().isEmpty) {
              showSnack(context, tr('User ID and subject are required.'));
              return false;
            }
            try {
              final res = await context.read<ClientStore>().api.post(
                '/admin/tickets',
                {
                  'user_id': userCtrl.text.trim(),
                  'subject': subjectCtrl.text.trim(),
                  'priority': priority,
                  'message': msgCtrl.text.trim(),
                  if (reportCtrl.text.trim().isNotEmpty)
                    'report_id': reportCtrl.text.trim(),
                },
              ) as Map;
              _pendingFocusId = '${res['_id']}';
              return true;
            } catch (e) {
              if (mounted) showSnack(context, errorText(e));
              return false;
            }
          },
        ),
      ],
    );

    userCtrl.dispose();
    subjectCtrl.dispose();
    msgCtrl.dispose();
    reportCtrl.dispose();
    if (created != null || _pendingFocusId != null) {
      await _load(preserveSelection: false);
    }
  }

  List<(String id, String name, String role)> _involvedUsers(
    Map<String, dynamic> t,
  ) {
    final seen = <String>{};
    final out = <(String, String, String)>[];
    void add(String? id, String? name, String role) {
      final clean = (id ?? '').trim();
      if (clean.isNotEmpty && seen.add(clean)) {
        out.add((clean, (name ?? '').trim().isEmpty ? clean : name!.trim(), role));
      }
    }

    final report = t['report'] as Map?;
    final content = report?['content'] as Map?;
    if (content != null && content['type'] == 'User') {
      add('${content['id'] ?? ''}', null, 'Reported');
    }
    if (report != null) {
      add(
        '${report['author_id'] ?? ''}',
        report['author_name'] as String?,
        'Reporter',
      );
    }
    add('${t['user_id'] ?? ''}', t['user_name'] as String?, 'Subject');
    return out;
  }

  Future<void> _moderateUser(
    BuildContext context,
    ClientStore store,
    String userId, {
    required bool suspend,
  }) async {
    final duration = await promptText(
      context,
      suspend
          ? 'Suspend duration (e.g. 24h, 7d, or blank = indefinite)'
          : 'Ban duration (e.g. 24h, 7d, or blank = permanent)',
      label: 'Duration',
    );
    if (duration == null || !context.mounted) return;
    final reason = await promptText(
      context,
      suspend ? 'Suspend reason' : 'Ban reason',
      label: 'Reason',
    );
    if (reason == null) return;
    var secs = 0;
    final d = duration.trim();
    if (d.isNotEmpty) {
      final m = RegExp(r'^(\d+)\s*([smhd]?)$').firstMatch(d.toLowerCase());
      if (m == null) {
        if (context.mounted) {
          showSnack(context, 'Unrecognised duration — use e.g. 24h or 7d');
        }
        return;
      }
      final n = int.parse(m.group(1)!);
      secs = switch (m.group(2)) {
        's' => n,
        'm' => n * 60,
        'h' => n * 3600,
        'd' => n * 86400,
        _ => n * 86400,
      };
    }
    try {
      if (suspend) {
        await store.api.post('/admin/users/$userId/restrict', {
          'action': 'suspend',
          if (secs > 0) 'duration_secs': secs,
          'reason': reason.trim(),
        });
      } else {
        await store.api.post('/admin/users/$userId/ban', {
          'reason': reason.trim(),
          if (secs > 0) 'duration_secs': secs,
        });
      }
      if (context.mounted) {
        showSnack(context, '${suspend ? 'Suspended' : 'Banned'} $userId');
      }
    } catch (e) {
      if (context.mounted) showSnack(context, errorText(e));
    }
  }

  Future<void> _liftModeration(
    BuildContext context,
    ClientStore store,
    String userId,
  ) async {
    final choice = await showAppDialog<String>(
      context,
      title: 'Lift moderation for $userId',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in ['Unsuspend account', 'Lift platform ban', 'Both'])
            ListTile(
              dense: true,
              title: Text(o),
              onTap: () => Navigator.pop(context, o),
            ),
        ],
      ),
      actions: const [],
    );
    if (choice == null || !mounted) return;
    try {
      if (choice != 'Lift platform ban') {
        await store.api.post('/admin/users/$userId/restrict', {
          'action': 'unsuspend',
        });
      }
      if (choice != 'Unsuspend account') {
        await store.api.delete('/admin/users/$userId/ban');
      }
      if (context.mounted) showSnack(context, 'Moderation lifted for $userId');
    } catch (e) {
      if (context.mounted) showSnack(context, errorText(e));
    }
  }

  void _openInspectorSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        // The sheet has its own element tree — page setState alone never
        // rebuilds it, which left Update Ticket disabled after edits. Inspector
        // mutations are routed back through sheetSetState via onMutate.
        builder: (ctx, sheetSetState) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.8,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          builder: (_, sc) => SingleChildScrollView(
            controller: sc,
            child: _buildInspectorPane(
              ctx.cs,
              inSheet: true,
              onMutate: sheetSetState,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final store = context.watch<ClientStore>();
    final tickets = _tickets ?? const <Map<String, dynamic>>[];
    final queueCounts = countHelpdeskQueues(
      tickets,
      currentUserId: store.userId,
    );
    final visible = filterHelpdeskTickets(
      tickets,
      queue: _queue,
      currentUserId: store.userId,
      priority: _priorityFilter,
      query: _searchCtrl.text,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1080;
        final medium = constraints.maxWidth >= 720;

        if (!medium) {
          if (_selectedId != null) {
            return _buildWorkspacePane(
              cs,
              showBackButton: true,
              inlineInspector: false,
            );
          }
          return _buildQueuePane(
            cs,
            store,
            visible,
            queueCounts,
            fullWidth: true,
          );
        }

        return Row(
          children: [
            SizedBox(
              width: wide ? 330 : 290,
              child: _buildQueuePane(
                cs,
                store,
                visible,
                queueCounts,
                fullWidth: false,
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: _buildWorkspacePane(
                cs,
                showBackButton: false,
                inlineInspector: wide,
              ),
            ),
            if (wide && _showInspector && _activeTicket != null) ...[
              const VerticalDivider(width: 1),
              SizedBox(
                width: 300,
                child: SingleChildScrollView(
                  child: _buildInspectorPane(cs, inSheet: false),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildQueuePane(
    ColorScheme cs,
    ClientStore store,
    List<Map<String, dynamic>> visible,
    Map<TicketQueue, int> queueCounts, {
    required bool fullWidth,
  }) {
    final canManage = store.canAdmin(ClientStore.adminManageReports);
    return Container(
      color: cs.surfaceContainerLowest,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.md, Gap.md, Gap.sm, Gap.sm),
            child: Row(
              children: [
                Icon(Icons.support_agent_outlined, size: 20, color: cs.primary),
                const SizedBox(width: Gap.xs),
                Expanded(
                  child: Text(
                    tr('Helpdesk'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Refresh'),
                  icon: const Icon(Icons.refresh, size: 18),
                  onPressed: () => _load(preserveSelection: true),
                ),
                if (canManage)
                  FilledButton.tonalIcon(
                    onPressed: _createTicketDialog,
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(tr('New')),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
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
                hintText: tr('Search subject, #id, user...'),
                prefixIcon: const Icon(Icons.search, size: 16),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 15),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                      )
                    : null,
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
          // Zammad-style saved queue tabs with live counts.
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Gap.md),
              children: [
                for (final q in TicketQueue.values) ...[
                  _QueueTabChip(
                    label: tr(q.label),
                    count: queueCounts[q] ?? 0,
                    selected: _queue == q,
                    highlight: q == TicketQueue.unassigned ||
                        q == TicketQueue.urgent,
                    onTap: () => setState(() => _queue = q),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: Gap.xs),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Row(
              children: [
                Text(
                  tr('Priority:'),
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final p in [
                          ('', 'Any'),
                          ('urgent', 'Urgent'),
                          ('high', 'High'),
                          ('normal', 'Normal'),
                          ('low', 'Low'),
                        ]) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setState(() => _priorityFilter = p.$1),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _priorityFilter == p.$1
                                    ? cs.primaryContainer
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                tr(p.$2),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: _priorityFilter == p.$1
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _priorityFilter == p.$1
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Gap.xs),
          const Divider(height: 1),
          Expanded(
            child: _error != null
                ? adminEmptyOrError(_error, false, '')
                : _loadingList
                ? const Center(child: CircularProgressIndicator())
                : visible.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.inbox_outlined,
                            size: 36,
                            color: cs.outline,
                          ),
                          const SizedBox(height: Gap.sm),
                          Text(
                            tr('No tickets in this queue.'),
                            style: TextStyle(color: cs.onSurfaceVariant),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(Gap.sm),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final t = visible[i];
                      final id = '${t['_id']}';
                      return _TicketQueueCard(
                        ticket: t,
                        selected: id == _selectedId && !fullWidth,
                        onTap: () => _selectTicketById(id),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildWorkspacePane(
    ColorScheme cs, {
    required bool showBackButton,
    required bool inlineInspector,
  }) {
    final store = context.watch<ClientStore>();
    final canManage = store.canAdmin(ClientStore.adminManageReports);

    if (_selectedId == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.support_agent_outlined, size: 48, color: cs.outline),
            const SizedBox(height: Gap.sm),
            Text(
              tr('Select a ticket from the queue'),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              tr('View report evidence, add internal notes, or reply to users.'),
              style: TextStyle(fontSize: 12, color: cs.outline),
            ),
          ],
        ),
      );
    }

    if (_loadingDetail &&
        (_activeTicket == null || '${_activeTicket?['_id']}' != _selectedId)) {
      // The workspace on screen belongs to the previous ticket — rendering
      // it editable while the next one loads invites saves onto the wrong
      // record, so show a plain loader instead.
      return const Center(child: CircularProgressIndicator());
    }

    final t = _activeTicket;
    if (t == null) {
      return Center(child: Text(tr('Ticket not found.')));
    }

    final id = '${t['_id']}';
    final shortId = id.length > 10 ? id.substring(id.length - 8) : id;
    final stMeta = ticketStatusMeta('${t['status'] ?? 'open'}', cs);
    final prMeta = ticketPriorityMeta('${t['priority'] ?? 'normal'}', cs);
    final assignedTo = '${t['assigned_to'] ?? ''}'.trim();
    final messages = (t['messages'] as List? ?? const [])
        .map((m) => (m as Map).cast<String, dynamic>())
        .toList();
    final report = (t['report'] as Map?)?.cast<String, dynamic>();
    final snapshots = (t['snapshots'] as List? ?? const [])
        .map((s) => (s as Map).cast<String, dynamic>())
        .toList();

    return Column(
      children: [
        // Top Ticket Header
        Container(
          padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.sm, Gap.sm),
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border(
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
          child: Row(
            children: [
              if (showBackButton) ...[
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
                    if (_editingSubject && canManage)
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _subjectCtrl,
                              autofocus: true,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                              decoration: const InputDecoration(
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onSubmitted: (_) => _patchActive({
                                'subject': _subjectCtrl.text.trim(),
                              }, toast: 'Subject updated.'),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.check, size: 18),
                            onPressed: () => _patchActive({
                              'subject': _subjectCtrl.text.trim(),
                            }, toast: 'Subject updated.'),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _subjectCtrl.text = '${t['subject'] ?? ''}';
                              setState(() => _editingSubject = false);
                            },
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              '${t['subject'] ?? tr('Untitled ticket')}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (canManage)
                            IconButton(
                              tooltip: tr('Edit subject'),
                              icon: const Icon(Icons.edit_outlined, size: 15),
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setState(() => _editingSubject = true),
                            ),
                        ],
                      ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        InkWell(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: id));
                            showSnack(context, tr('Copied ticket ID.'));
                          },
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '#$shortId',
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                        AdminStatusPill(
                          label: stMeta.label,
                          color: stMeta.color,
                          icon: stMeta.icon,
                          compact: true,
                        ),
                        AdminStatusPill(
                          label: prMeta.label,
                          color: prMeta.color,
                          icon: prMeta.icon,
                          compact: true,
                        ),
                        if (t['user_name'] != null || t['user_id'] != null)
                          Text(
                            '${t['user_name'] ?? t['user_id']}',
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (canManage && assignedTo.isEmpty) ...[
                const SizedBox(width: Gap.xs),
                FilledButton.tonalIcon(
                  onPressed: _saving ? null : _assignToMe,
                  icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                  label: Text(tr('Take')),
                ),
              ],
              IconButton(
                tooltip: tr('Refresh ticket'),
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: () => _selectTicketById(id),
              ),
              IconButton(
                tooltip: tr('Ticket inspector'),
                icon: Icon(
                  inlineInspector && _showInspector
                      ? Icons.view_sidebar
                      : Icons.view_sidebar_outlined,
                  size: 20,
                ),
                onPressed: () {
                  if (inlineInspector) {
                    setState(() => _showInspector = !_showInspector);
                  } else {
                    _openInspectorSheet();
                  }
                },
              ),
            ],
          ),
        ),
        if (_loadingDetail) const LinearProgressIndicator(minHeight: 2),
        // Chronological Article Stream + Linked Report Evidence
        Expanded(
          child: ListView(
            controller: _threadScroll,
            padding: const EdgeInsets.all(Gap.md),
            children: [
              if (report != null) ...[
                _buildReportEvidenceCard(cs, report, snapshots, canManage),
                const SizedBox(height: Gap.md),
              ] else if (t['report_id'] != null &&
                  '${t['report_id']}'.isNotEmpty) ...[
                _buildReportLinkBanner(cs, '${t['report_id']}'),
                const SizedBox(height: Gap.md),
              ],
              if (messages.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.xl),
                  child: Center(
                    child: Text(
                      tr('No messages yet. Start the conversation below.'),
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                )
              else
                for (final m in messages) ...[
                  _ArticleCard(message: m),
                  const SizedBox(height: Gap.sm),
                ],
            ],
          ),
        ),
        // Zammad-Style Bottom Composer (Public Reply vs Internal Note)
        if (canManage) _buildComposerDock(cs),
      ],
    );
  }

  Widget _buildReportEvidenceCard(
    ColorScheme cs,
    Map<String, dynamic> report,
    List<Map<String, dynamic>> snapshots,
    bool canManage,
  ) {
    final rStatus = '${report['status'] ?? 'Created'}';
    final rMeta = reportStatusMeta(rStatus, cs);
    final content = (report['content'] as Map?)?.cast<String, dynamic>();
    final reason = '${content?['report_reason'] ?? 'Safety Report'}';
    final targetType = '${content?['type'] ?? ''}';
    final targetId = '${content?['id'] ?? ''}';
    final reporter = '${report['author_name'] ?? report['author_id'] ?? ''}';
    final extra = '${report['additional_context'] ?? ''}'.trim();
    final rid = '${report['id'] ?? ''}';

    return Container(
      padding: const EdgeInsets.all(Gap.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: rMeta.color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.flag_outlined, size: 17, color: rMeta.color),
              const SizedBox(width: 6),
              Text(
                tr('Linked Safety Report'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              AdminStatusPill(
                label: rMeta.label,
                color: rMeta.color,
                compact: true,
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => context.goPath('/admin?s=reports&rid=$rid'),
                icon: const Icon(Icons.open_in_new, size: 14),
                label: Text(tr('Open')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                '${tr('Reason')}: $reason',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              if (targetType.isNotEmpty)
                Text(
                  '$targetType: $targetId',
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: cs.onSurfaceVariant,
                  ),
                ),
              Text(
                '${tr('Reporter')}: $reporter',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
          ),
          if (extra.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(Gap.sm),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              child: Text(extra, style: const TextStyle(fontSize: 13)),
            ),
          ],
          if (snapshots.isNotEmpty) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: () => setState(() => _showSnapshots = !_showSnapshots),
              child: Row(
                children: [
                  Icon(
                    _showSnapshots
                        ? Icons.expand_less
                        : Icons.expand_more,
                    size: 16,
                    color: cs.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${tr('Evidence Snapshots')} (${snapshots.length})',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: cs.primary,
                    ),
                  ),
                ],
              ),
            ),
            if (_showSnapshots) ...[
              const SizedBox(height: 6),
              for (final snap in snapshots)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(Gap.sm),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(Radii.sm),
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: SelectableText(
                    formatSnapshotPreview(snap['content']),
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
            ],
          ],
          if (canManage && rStatus == 'Created') ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () =>
                      _resolveLinkedReport(report, reject: false),
                  icon: const Icon(Icons.check, size: 15),
                  label: Text(tr('Resolve report')),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      _resolveLinkedReport(report, reject: true),
                  icon: const Icon(Icons.close, size: 15),
                  label: Text(tr('Reject report')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportLinkBanner(ColorScheme cs, String reportId) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: Gap.sm),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(Icons.flag_outlined, size: 16, color: cs.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${tr('Linked Report')}: $reportId',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: () => context.goPath('/admin?s=reports&rid=$reportId'),
            child: Text(tr('View report')),
          ),
        ],
      ),
    );
  }

  Widget _buildComposerDock(ColorScheme cs) {
    final noteAccent = Colors.amber.shade700;
    final bgColor = _internalMode
        ? noteAccent.withValues(alpha: 0.08)
        : cs.surfaceContainerLowest;
    final borderColor = _internalMode
        ? noteAccent.withValues(alpha: 0.55)
        : cs.outlineVariant.withValues(alpha: 0.7);

    return Container(
      padding: const EdgeInsets.all(Gap.md),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(top: BorderSide(color: borderColor, width: 1.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: const Icon(Icons.reply, size: 15),
                    label: Text(tr('Public Reply')),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: const Icon(Icons.lock_outline, size: 15),
                    label: Text(tr('Internal Note')),
                  ),
                ],
                selected: {_internalMode},
                onSelectionChanged: (s) =>
                    setState(() => _internalMode = s.single),
              ),
              const SizedBox(width: Gap.sm),
              PopupMenuButton<TicketMacro>(
                tooltip: tr('Insert macro'),
                onSelected: (macro) {
                  setState(() {
                    _internalMode = macro.internal;
                    _replyCtrl.text = macro.body;
                    if (macro.nextStatus != null) {
                      _draftStatus = macro.nextStatus!;
                    }
                  });
                },
                itemBuilder: (_) => [
                  for (final m in defaultHelpdeskMacros)
                    PopupMenuItem(
                      value: m,
                      child: Row(
                        children: [
                          Icon(
                            m.internal
                                ? Icons.lock_outline
                                : Icons.flash_on_outlined,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Text(tr(m.name)),
                        ],
                      ),
                    ),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(Radii.md),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.bolt, size: 15),
                      const SizedBox(width: 4),
                      Text(
                        tr('Macros'),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              if (_internalMode)
                Text(
                  tr('Visible only to staff'),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: noteAccent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: Gap.sm),
          TextField(
            controller: _replyCtrl,
            minLines: 2,
            maxLines: 5,
            maxLength: 10000,
            decoration: InputDecoration(
              counterText: '',
              hintText: _internalMode
                  ? tr('Write an internal staff note...')
                  : tr('Write a public reply to the user...'),
              filled: true,
              fillColor: cs.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.md),
                borderSide: BorderSide(color: borderColor),
              ),
            ),
          ),
          const SizedBox(height: Gap.sm),
          Row(
            children: [
              const Spacer(),
              if (_draftStatus != 'resolved' && _draftStatus != 'closed') ...[
                OutlinedButton.icon(
                  onPressed: _saving
                      ? null
                      : () => _sendReply(overrideStatus: 'resolved'),
                  icon: const Icon(Icons.check_circle_outline, size: 16),
                  label: Text(
                    _internalMode
                        ? tr('Note & Resolve')
                        : tr('Send & Resolve'),
                  ),
                ),
                const SizedBox(width: Gap.sm),
              ],
              FilledButton.icon(
                style: _internalMode
                    ? FilledButton.styleFrom(
                        backgroundColor: noteAccent,
                        foregroundColor: Colors.white,
                      )
                    : null,
                onPressed: _saving ? null : () => _sendReply(),
                icon: _saving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        _internalMode ? Icons.lock_outline : Icons.send,
                        size: 16,
                      ),
                label: Text(
                  _internalMode ? tr('Add Internal Note') : tr('Send Reply'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInspectorPane(
    ColorScheme cs, {
    required bool inSheet,
    void Function(void Function())? onMutate,
  }) {
    final store = context.watch<ClientStore>();
    final canManage = store.canAdmin(ClientStore.adminManageReports);
    final canModerate = store.canAdmin(ClientStore.adminEditUsers);
    final t = _activeTicket;
    if (t == null) return const SizedBox.shrink();

    // Applies the mutation to page state and, when rendered inside the modal
    // sheet, rebuilds the sheet too so dependent controls (the save button's
    // enabled state) re-evaluate immediately.
    void mutate(void Function() fn) {
      setState(fn);
      onMutate?.call(() {});
    }

    final involved = _involvedUsers(t);

    // Build staff options ensuring current assignee is always selectable.
    final staffMap = <String, String>{};
    for (final s in _staff) {
      final uid = '${s['_id'] ?? s['id'] ?? ''}';
      if (uid.isEmpty) continue;
      final uname = '${s['display_name'] ?? s['username'] ?? uid}';
      staffMap[uid] = uname;
    }
    final meId = store.userId ?? '';
    if (meId.isNotEmpty) {
      staffMap.putIfAbsent(
        meId,
        () => '${store.me?['username'] ?? tr('Me')}',
      );
    }
    if (_draftAssignedTo.isNotEmpty) {
      staffMap.putIfAbsent(
        _draftAssignedTo,
        () => '${t['assigned_to_name'] ?? _draftAssignedTo}',
      );
    }

    return Container(
      color: cs.surfaceContainerLowest,
      padding: const EdgeInsets.all(Gap.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                tr('Ticket Details'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (inSheet)
                IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => Navigator.pop(context),
                ),
            ],
          ),
          const SizedBox(height: Gap.md),
          _inspectorLabel(cs, 'Status'),
          const SizedBox(height: 4),
          _styledDropdown(
            cs,
            value: _draftStatus,
            enabled: canManage,
            items: const [
              ('open', 'Open'),
              ('in_progress', 'In Progress'),
              ('resolved', 'Resolved'),
              ('closed', 'Closed'),
            ],
            onChanged: (v) => mutate(() => _draftStatus = v),
          ),
          const SizedBox(height: Gap.sm),
          _inspectorLabel(cs, 'Priority'),
          const SizedBox(height: 4),
          _styledDropdown(
            cs,
            value: _draftPriority,
            enabled: canManage,
            items: const [
              ('low', 'Low'),
              ('normal', 'Normal'),
              ('high', 'High'),
              ('urgent', 'Urgent'),
            ],
            onChanged: (v) => mutate(() => _draftPriority = v),
          ),
          const SizedBox(height: Gap.sm),
          _inspectorLabel(cs, 'Owner / Assignee'),
          const SizedBox(height: 4),
          _styledDropdown(
            cs,
            value: _draftAssignedTo,
            enabled: canManage,
            items: [
              ('', tr('Unassigned')),
              for (final e in staffMap.entries) (e.key, e.value),
            ],
            onChanged: (v) => mutate(() => _draftAssignedTo = v),
          ),
          if (canManage) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: [
                if (meId.isNotEmpty && _draftAssignedTo != meId)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(tr('Assign to me')),
                    onPressed: () => mutate(() => _draftAssignedTo = meId),
                  ),
                if (_draftAssignedTo.isNotEmpty)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(tr('Unassign')),
                    onPressed: () => mutate(() => _draftAssignedTo = ''),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Gap.md),
          _inspectorLabel(cs, 'Staff Scratchpad'),
          const SizedBox(height: 4),
          TextField(
            controller: _notesCtrl,
            enabled: canManage,
            minLines: 3,
            maxLines: 5,
            maxLength: 5000,
            onChanged: (_) => mutate(() {}),
            style: const TextStyle(fontSize: 12),
            decoration: InputDecoration(
              counterText: '',
              hintText: tr('Persistent internal notes...'),
              filled: true,
              fillColor: cs.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.md),
              ),
            ),
          ),
          if (canManage) ...[
            const SizedBox(height: Gap.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving || !_hasPropertyChanges
                    ? null
                    : () => _patchActive(
                        _changedProps(),
                        toast: 'Ticket properties saved.',
                      ),
                child: Text(tr('Update Ticket')),
              ),
            ),
          ],
          const Divider(height: 24),
          _inspectorLabel(cs, 'Involved Users'),
          const SizedBox(height: Gap.xs),
          for (final u in involved)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: Gap.sm),
              padding: const EdgeInsets.all(Gap.sm),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      AdminStatusPill(
                        label: u.$3,
                        color: u.$3 == 'Reported' ? cs.error : cs.primary,
                        compact: true,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          u.$2,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Inspect user'),
                        icon: const Icon(Icons.open_in_new, size: 14),
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            context.goPath('/admin?s=users&uid=${u.$1}'),
                      ),
                    ],
                  ),
                  Text(
                    u.$1,
                    style: TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                      color: cs.outline,
                    ),
                  ),
                  if (canModerate) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(
                            Icons.pause_circle_outline,
                            size: 14,
                          ),
                          label: Text(
                            tr('Suspend'),
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () => _moderateUser(
                            context,
                            store,
                            u.$1,
                            suspend: true,
                          ),
                        ),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.block, size: 14),
                          label: Text(
                            tr('Ban'),
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () => _moderateUser(
                            context,
                            store,
                            u.$1,
                            suspend: false,
                          ),
                        ),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.undo, size: 14),
                          label: Text(
                            tr('Lift'),
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () =>
                              _liftModeration(context, store, u.$1),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          const Divider(height: 20),
          _metaLine(
            cs,
            'Created',
            formatAdminRelativeTime(t['created_at'] as String?),
          ),
          _metaLine(
            cs,
            'Updated',
            formatAdminRelativeTime(t['updated_at'] as String?),
          ),
          if (t['closed_at'] != null)
            _metaLine(
              cs,
              'Closed',
              formatAdminRelativeTime(t['closed_at'] as String?),
            ),
        ],
      ),
    );
  }

  Widget _inspectorLabel(ColorScheme cs, String label) => Text(
    tr(label).toUpperCase(),
    style: TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.6,
      color: cs.onSurfaceVariant,
    ),
  );

  Widget _metaLine(ColorScheme cs, String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Text(
          tr(k),
          style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
        ),
        const Spacer(),
        Text(
          v.isEmpty ? '—' : v,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );

  Widget _styledDropdown(
    ColorScheme cs, {
    required String value,
    required bool enabled,
    required List<(String, String)> items,
    required ValueChanged<String> onChanged,
  }) {
    final safeValue = items.any((e) => e.$1 == value) ? value : items.first.$1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: safeValue,
          isExpanded: true,
          isDense: true,
          items: [
            for (final item in items)
              DropdownMenuItem(
                value: item.$1,
                child: Text(
                  tr(item.$2),
                  style: const TextStyle(fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: enabled
              ? (v) {
                  if (v != null) onChanged(v);
                }
              : null,
        ),
      ),
    );
  }
}

class _QueueTabChip extends StatelessWidget {
  const _QueueTabChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.highlight = false,
  });

  final String label;
  final int count;
  final bool selected;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final bg = selected ? cs.primaryContainer : cs.surfaceContainerHigh;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: highlight && !selected
                        ? cs.error
                        : (selected
                            ? cs.primary
                            : cs.outline.withValues(alpha: 0.25)),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: (highlight && !selected) || selected
                          ? cs.onPrimary
                          : cs.onSurface,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TicketQueueCard extends StatelessWidget {
  const _TicketQueueCard({
    required this.ticket,
    required this.selected,
    required this.onTap,
  });

  final Map<String, dynamic> ticket;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final stMeta = ticketStatusMeta('${ticket['status'] ?? 'open'}', cs);
    final prMeta = ticketPriorityMeta('${ticket['priority'] ?? 'normal'}', cs);
    final assigned = '${ticket['assigned_to'] ?? ''}'.trim();
    final assignedName = '${ticket['assigned_to_name'] ?? assigned}'.trim();
    final userName = '${ticket['user_name'] ?? ticket['user_id'] ?? ''}';
    final msgCount = (ticket['message_count'] as num?)?.toInt() ??
        ((ticket['messages'] as List?)?.length ?? 0);
    final hasReport = '${ticket['report_id'] ?? ''}'.isNotEmpty;
    final updated = formatAdminRelativeTime(
      (ticket['updated_at'] ?? ticket['created_at']) as String?,
    );

    return Material(
      color: selected ? cs.secondaryContainer : cs.surface,
      borderRadius: BorderRadius.circular(Radii.md),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.md),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(
              color: selected
                  ? cs.primary
                  : cs.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 4,
                  decoration: BoxDecoration(
                    color: prMeta.color,
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(Radii.md),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${ticket['subject'] ?? tr('Untitled')}',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              updated,
                              style: TextStyle(
                                fontSize: 10,
                                color: cs.outline,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          userName,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            AdminStatusPill(
                              label: stMeta.label,
                              color: stMeta.color,
                              compact: true,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                assigned.isEmpty
                                    ? tr('Unassigned')
                                    : '→ $assignedName',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: assigned.isEmpty
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: assigned.isEmpty
                                      ? Colors.amber.shade800
                                      : cs.onSurfaceVariant,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (hasReport) ...[
                              Icon(
                                Icons.flag_outlined,
                                size: 13,
                                color: cs.error,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Icon(
                              Icons.chat_bubble_outline,
                              size: 12,
                              color: cs.outline,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '$msgCount',
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.outline,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ArticleCard extends StatelessWidget {
  const _ArticleCard({required this.message});
  final Map<String, dynamic> message;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final isStaff = message['is_staff'] == true;
    final isInternal = message['is_internal'] == true;
    final author = '${message['author_name'] ?? message['author_id'] ?? ''}';
    final time = formatAdminRelativeTime(message['created_at'] as String?);
    final noteAccent = Colors.amber.shade800;

    final Color bg;
    final Color border;
    final IconData icon;
    final Color badgeColor;
    final String roleLabel;

    if (isInternal) {
      bg = Colors.amber.withValues(alpha: 0.11);
      border = noteAccent.withValues(alpha: 0.45);
      icon = Icons.lock_outline;
      badgeColor = noteAccent;
      roleLabel = 'Internal Note';
    } else if (isStaff) {
      bg = cs.primaryContainer.withValues(alpha: 0.28);
      border = cs.primary.withValues(alpha: 0.35);
      icon = Icons.support_agent_outlined;
      badgeColor = cs.primary;
      roleLabel = 'Staff Reply';
    } else {
      bg = cs.surfaceContainerLow;
      border = cs.outlineVariant.withValues(alpha: 0.6);
      icon = Icons.person_outline;
      badgeColor = cs.onSurfaceVariant;
      roleLabel = 'User';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Gap.md),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: badgeColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  author,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              AdminStatusPill(
                label: roleLabel,
                color: badgeColor,
                compact: true,
              ),
              if (time.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  time,
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
              ],
            ],
          ),
          const SizedBox(height: Gap.sm),
          SelectableText(
            '${message['body'] ?? ''}',
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
        ],
      ),
    );
  }
}
