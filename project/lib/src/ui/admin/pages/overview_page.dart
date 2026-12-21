import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../router.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';

class OverviewView extends StatefulWidget {
  const OverviewView({super.key});
  @override
  State<OverviewView> createState() => _OverviewViewState();
}

class _OverviewViewState extends State<OverviewView> {
  Map<String, dynamic>? _stats;
  List<Map<String, dynamic>>? _recent;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final api = context.read<ClientStore>().api;
    try {
      final results = await Future.wait<dynamic>([
        api.get('/admin/overview'),
        api.get('/admin/audit', query: {'limit': '12'}),
      ]);
      final stats = results[0] as Map;
      final audit = results[1] as List;
      if (mounted) {
        setState(() {
          _stats = stats.cast<String, dynamic>();
          _recent = audit
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
          _error = null;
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

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final stats = _stats;
    if (stats == null || _error != null) {
      return adminEmptyOrError(_error, _loading, tr('No data.'));
    }

    int count(String key) => (stats[key] as num?)?.toInt() ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdminPageHeader(
          title: 'Overview',
          subtitle: 'Live helpdesk queues, safety metrics, and recent staff activity',
          actions: [
            FilledButton.tonalIcon(
              onPressed: () => context.goPath('/admin?s=tickets'),
              icon: const Icon(Icons.support_agent_outlined, size: 18),
              label: Text(tr('Open Helpdesk')),
            ),
            IconButton(
              tooltip: tr('Refresh'),
              onPressed: _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Gap.md, Gap.sm, Gap.md, Gap.xl),
            children: [
              _sectionTitle(cs, 'Helpdesk & Moderation Queues'),
              const SizedBox(height: Gap.sm),
              Wrap(
                spacing: Gap.md,
                runSpacing: Gap.md,
                children: [
                  AdminStatCard(
                    label: 'Open Tickets',
                    value: '${count('open_tickets')}',
                    subtitle: '${count('in_progress_tickets')} in progress',
                    icon: Icons.support_agent_outlined,
                    accent: cs.primary,
                    onTap: () => context.goPath('/admin?s=tickets'),
                  ),
                  AdminStatCard(
                    label: 'Unassigned Tickets',
                    value: '${count('unassigned_tickets')}',
                    subtitle: 'Awaiting staff owner',
                    icon: Icons.person_search_outlined,
                    accent: Colors.amber.shade700,
                    onTap: () => context.goPath('/admin?s=tickets'),
                  ),
                  AdminStatCard(
                    label: 'High / Urgent',
                    value: '${count('urgent_tickets')}',
                    subtitle: 'Priority tickets',
                    icon: Icons.priority_high,
                    accent: cs.error,
                    onTap: () => context.goPath('/admin?s=tickets'),
                  ),
                  AdminStatCard(
                    label: 'Open Reports',
                    value: '${count('open_reports')}',
                    subtitle: '${count('total_reports')} total reports',
                    icon: Icons.flag_outlined,
                    accent: Colors.deepOrange.shade600,
                    onTap: () => context.goPath('/admin?s=reports'),
                  ),
                ],
              ),
              const SizedBox(height: Gap.lg),
              _sectionTitle(cs, 'Platform Health'),
              const SizedBox(height: Gap.sm),
              Wrap(
                spacing: Gap.md,
                runSpacing: Gap.md,
                children: [
                  AdminStatCard(
                    label: 'Users',
                    value: '${count('users')}',
                    icon: Icons.people_outline,
                    accent: cs.primary,
                    onTap: () => context.goPath('/admin?s=users'),
                  ),
                  AdminStatCard(
                    label: 'Servers',
                    value: '${count('servers')}',
                    icon: Icons.dns_outlined,
                    accent: cs.secondary,
                    onTap: () => context.goPath('/admin?s=servers'),
                  ),
                  AdminStatCard(
                    label: 'Safety Strikes',
                    value: '${count('strikes')}',
                    icon: Icons.gavel_outlined,
                    accent: Colors.amber.shade700,
                    onTap: () => context.goPath('/admin?s=strikes'),
                  ),
                  AdminStatCard(
                    label: 'Active Bans',
                    value: '${count('active_bans')}',
                    icon: Icons.block_outlined,
                    accent: cs.error,
                    onTap: () => context.goPath('/admin?s=bans'),
                  ),
                  AdminStatCard(
                    label: 'Pending Shield',
                    value: '${count('pending_shield_scans')}',
                    icon: Icons.shield_outlined,
                    accent: cs.tertiary,
                  ),
                ],
              ),
              const SizedBox(height: Gap.lg),
              Row(
                children: [
                  Expanded(child: _sectionTitle(cs, 'Recent Staff Activity')),
                  TextButton(
                    onPressed: () => context.goPath('/admin?s=audit'),
                    child: Text(tr('View full log')),
                  ),
                ],
              ),
              const SizedBox(height: Gap.xs),
              Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(Radii.lg),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: 0.6),
                  ),
                ),
                child: Column(
                  children: [
                    if ((_recent ?? const []).isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(Gap.lg),
                        child: Text(
                          tr('No recent audit entries.'),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      )
                    else
                      for (var i = 0; i < _recent!.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            color: cs.outlineVariant.withValues(alpha: 0.4),
                          ),
                        _auditRow(cs, _recent![i]),
                      ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(ColorScheme cs, String title) => Text(
    tr(title),
    style: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.3,
      color: cs.onSurfaceVariant,
    ),
  );

  Widget _auditRow(ColorScheme cs, Map<String, dynamic> e) {
    final action = '${e['action'] ?? ''}';
    final targetType = '${e['target_type'] ?? ''}';
    final targetId = '${e['target_id'] ?? ''}';
    final actorId = '${e['actor_id'] ?? ''}';
    return ListTile(
      dense: true,
      leading: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(Radii.sm),
        ),
        child: Icon(Icons.history, size: 16, color: cs.onSurfaceVariant),
      ),
      title: Text(
        action,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '$targetType $targetId — by $actorId'.trim(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      ),
      trailing: Text(
        formatAdminRelativeTime(e['created_at'] as String?),
        style: TextStyle(fontSize: 11, color: cs.outline),
      ),
    );
  }
}
