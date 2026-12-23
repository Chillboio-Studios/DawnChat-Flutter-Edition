import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';

/// Shared scaffold for admin pages: optional trailing action + scrolling list.
class AdminListScaffold extends StatelessWidget {
  const AdminListScaffold({
    super.key,
    required this.children,
    this.trailing,
  });
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (trailing != null)
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.all(Gap.md),
            child: trailing,
          ),
        ),
      Expanded(child: ListView(children: children)),
    ],
  );
}

/// Standard page header used across admin sections.
class AdminPageHeader extends StatelessWidget {
  const AdminPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
  });
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.md, Gap.md, Gap.md, Gap.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr(title),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ),
              for (final a in actions) ...[const SizedBox(width: Gap.sm), a],
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              tr(subtitle!),
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// Loading / error / empty state helper for admin pages.
Widget adminEmptyOrError(String? error, bool loading, String empty) {
  if (error != null) return Center(child: Text(error));
  if (loading) return const Center(child: CircularProgressIndicator());
  return Center(child: Text(tr(empty)));
}

/// Loading / error / empty state helper for admin pages.
Widget adminState({
  String? error,
  bool loading = false,
  String? empty,
}) {
  if (error != null) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Text(error, style: const TextStyle(color: Colors.red)),
      ),
    );
  }
  if (loading) return const Center(child: CircularProgressIndicator());
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(Gap.xl),
      child: Text(
        empty != null ? tr(empty) : tr('Nothing here yet.'),
        style: const TextStyle(color: Colors.grey),
      ),
    ),
  );
}

/// Two-state segmented control styled like the role permission editor,
/// but with only yes/no (used for admin permissions and badges).
class AdminYesNo extends StatelessWidget {
  const AdminYesNo({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: [
      ButtonSegment(
        value: false,
        icon: const Icon(Icons.close),
        tooltip: tr('No'),
      ),
      ButtonSegment(
        value: true,
        icon: const Icon(Icons.check),
        tooltip: tr('Yes'),
      ),
    ],
    selected: {value},
    onSelectionChanged: enabled
        ? (s) => onChanged(s.single)
        : null,
  );
}

/// One labelled row inside [AdminToggleList].
class AdminToggleRow extends StatelessWidget {
  const AdminToggleRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.description,
  });
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final control = AdminYesNo(
            value: value,
            enabled: enabled,
            onChanged: onChanged,
          );
          final labelWidget = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(label), style: TextStyle(color: cs.onSurface)),
              if (description != null)
                Text(
                  tr(description!),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
            ],
          );
          if (constraints.maxWidth < 360) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [labelWidget, control],
            );
          }
          return Row(
            children: [Expanded(child: labelWidget), control],
          );
        },
      ),
    );
  }
}

/// Scrollable list of yes/no toggles inside a settings-style card.
class AdminToggleList extends StatelessWidget {
  const AdminToggleList({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CategoryGroup(children: children);
}

/// Admin permission wire keys matching the backend models.
const adminPermissionEntries = <(String, String, String)>[
  ('View Users', 'com.dawnchat.admin.ViewUsers', 'View the user directory and profiles'),
  ('Edit Users', 'com.dawnchat.admin.EditUsers', 'Edit profiles, badges, avatars and identity'),
  ('Ban Users', 'com.dawnchat.admin.BanUsers', 'Ban, unban, suspend and restrict accounts'),
  ('View Reports', 'com.dawnchat.admin.ViewReports', 'View safety reports and tickets'),
  ('Manage Reports', 'com.dawnchat.admin.ManageReports', 'Resolve reports and work tickets'),
  ('View Audit', 'com.dawnchat.admin.ViewAudit', 'View the platform audit log and history'),
  ('View Servers', 'com.dawnchat.admin.ViewServers', 'View the server directory'),
  ('Edit Servers', 'com.dawnchat.admin.EditServers', 'Edit or remove server listings'),
  ('Broadcast', 'com.dawnchat.admin.Broadcast', 'Post announcements and manage changelogs'),
  ('Impersonate Users', 'com.dawnchat.admin.ImpersonateUsers', 'Mint sessions as another user'),
  ('View Tickets', 'com.dawnchat.admin.ViewTickets', 'View helpdesk tickets'),
  ('Manage Tickets', 'com.dawnchat.admin.ManageTickets', 'Create, reply to and resolve tickets'),
  ('View Bots', 'com.dawnchat.admin.ViewBots', 'View the bot directory'),
  ('Manage Bots', 'com.dawnchat.admin.ManageBots', 'Edit, delete and reset bot tokens'),
  ('Manage Changelogs', 'com.dawnchat.admin.ManageChangelogs', 'Create and edit changelog entries'),
  ('View Diagnostics', 'com.dawnchat.admin.ViewDiagnostics', 'View node and infrastructure health'),
  ('Manage Legal', 'com.dawnchat.admin.ManageLegal', 'Manage legal documents and policy content'),
  ('Manage Discover', 'com.dawnchat.admin.ManageDiscover', 'Review and curate discover listings'),
];

/// Editor for a user's admin permission map using yes/no toggles.
/// Returns the updated sparse wire map via [onChanged].
class AdminPermEditor extends StatelessWidget {
  const AdminPermEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });
  final Map<String, bool> value;
  final ValueChanged<Map<String, bool>> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => AdminToggleList(
    children: [
      for (final (label, key, desc) in adminPermissionEntries)
        AdminToggleRow(
          label: label,
          description: desc,
          enabled: enabled,
          value: value[key] == true,
          onChanged: (v) {
            final next = Map<String, bool>.of(value);
            if (v) {
              next[key] = true;
            } else {
              // Explicit false, never removal: the backend only writes keys
              // present in the payload, so dropping the key would silently
              // leave the value untouched instead of clearing it.
              next[key] = false;
            }
            onChanged(next);
          },
        ),
    ],
  );
}

/// Known user badge keys (mirrors profile badge rendering).
const adminBadgeEntries = <(String, String)>[
  ('Developer', 'com.dawnchat.badges.Developer'),
  ('Translator', 'com.dawnchat.badges.Translator'),
  ('Supporter', 'com.dawnchat.badges.Supporter'),
  ('Responsible Disclosure', 'com.dawnchat.badges.ResponsibleDisclosure'),
  ('Founder', 'com.dawnchat.badges.Founder'),
  ('Moderation', 'com.dawnchat.badges.PlatformModeration'),
  ('Active Supporter', 'com.dawnchat.badges.ActiveSupporter'),
  ('Paw', 'com.dawnchat.badges.Paw'),
  ('Early Adopter', 'com.dawnchat.badges.EarlyAdopter'),
  ('Joke', 'com.dawnchat.badges.ReservedRelevantJokeBadge1'),
];

/// Editor for a user's badge map using yes/no toggles.
class AdminBadgeEditor extends StatelessWidget {
  const AdminBadgeEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });
  final Map<String, bool> value;
  final ValueChanged<Map<String, bool>> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final knownKeys = adminBadgeEntries.map((e) => e.$2).toSet();
    final unknownCount =
        value.keys.where((k) => value[k] == true && !knownKeys.contains(k)).length;
    return AdminToggleList(
      children: [
        for (final (label, key) in adminBadgeEntries)
          AdminToggleRow(
            label: label,
            enabled: enabled,
            value: value[key] == true,
            onChanged: (v) {
              final next = Map<String, bool>.of(value);
              if (v) {
                next[key] = true;
              } else {
                // Explicit false, never removal: the backend only writes
                // keys present in the payload, so dropping the key would
                // silently leave the value untouched instead of clearing it.
                next[key] = false;
              }
              onChanged(next);
            },
          ),
        // Preserve unknown keys so saving never silently drops them.
        if (unknownCount > 0)
          AdminToggleRow(
            label: 'Other badges ($unknownCount)',
            enabled: false,
            value: true,
            onChanged: (_) {},
          ),
      ],
    );
  }
}


/// Editor for a staff member's admin role assignments. Mutations apply
/// immediately — assignments live on separate endpoints from the user edit
/// payload, so batching them into the dialog's Save would never send them.
class AdminUserRolesEditor extends StatefulWidget {
  const AdminUserRolesEditor({
    super.key,
    required this.userId,
    this.enabled = true,
  });
  final String userId;
  final bool enabled;

  @override
  State<AdminUserRolesEditor> createState() => _AdminUserRolesEditorState();
}

class _AdminUserRolesEditorState extends State<AdminUserRolesEditor> {
  List<Map<String, dynamic>>? _roles;
  final Set<String> _assigned = {};
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = context.read<ClientStore>().api;
      final all = await api.get('/admin/roles') as Map;
      final mine = await api.get('/admin/users/${widget.userId}/roles') as Map;
      if (mounted) {
        setState(() {
          _roles = ((all['roles'] as List?) ?? const [])
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
          _assigned
            ..clear()
            ..addAll(
              ((mine['roles'] as List?) ?? const [])
                  .map((e) => '${(e as Map)['id']}'),
            );
        });
      }
    } catch (_) {
      // A failed load renders as an empty list; the dialog is still usable
      // for everything else and the panel is privileged-debuggable anyway.
      if (mounted) setState(() => _roles = const []);
    }
  }

  Future<void> _toggle(Map<String, dynamic> role, bool assign) async {
    final id = '${role['id']}';
    if (_busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      final api = context.read<ClientStore>().api;
      if (assign) {
        await api.put('/admin/users/${widget.userId}/roles/$id', const {});
      } else {
        await api.delete('/admin/users/${widget.userId}/roles/$id');
      }
      if (mounted) {
        setState(() {
          if (assign) {
            _assigned.add(id);
          } else {
            _assigned.remove(id);
          }
        });
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = _roles;
    if (roles == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Gap.sm),
        child: LinearProgressIndicator(),
      );
    }
    if (roles.isEmpty) {
      return Text(
        tr('No admin roles exist yet.'),
        style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant),
      );
    }
    return AdminToggleList(
      children: [
        for (final role in roles)
          AdminToggleRow(
            label: '${role['name']}',
            description: tr('{p} permission(s)', {
              'p': ((role['permissions'] as Map?) ?? const {})
                  .values
                  .where((v) => v == true)
                  .length,
            }),
            enabled: widget.enabled && !_busy.contains('${role['id']}'),
            value: _assigned.contains('${role['id']}'),
            onChanged: (v) => _toggle(role, v),
          ),
      ],
    );
  }
}

/// Small helper: show a yes/no confirm dialog.
Future<bool> confirmYesNo(
  BuildContext context, {
  required String title,
  String? body,
  String confirmLabel = 'Confirm',
  bool destructive = false,
}) async {
  final cs = context.cs;
  final result = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: br(Radii.xl)),
      title: Text(tr(title)),
      content: body == null
          ? null
          : Text(tr(body), style: const TextStyle(fontSize: 14)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: Text(tr('Cancel')),
        ),
        TextButton(
          style: destructive
              ? TextButton.styleFrom(foregroundColor: cs.error)
              : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(tr(confirmLabel)),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Visual metadata for helpdesk ticket statuses.
({String label, Color color, IconData icon}) ticketStatusMeta(
  String status,
  ColorScheme cs,
) {
  return switch (status) {
    'open' => (
      label: 'Open',
      color: cs.primary,
      icon: Icons.markunread_outlined,
    ),
    'in_progress' => (
      label: 'In Progress',
      color: Colors.amber.shade700,
      icon: Icons.pending_actions_outlined,
    ),
    'resolved' => (
      label: 'Resolved',
      color: Colors.green.shade600,
      icon: Icons.check_circle_outline,
    ),
    'closed' => (
      label: 'Closed',
      color: cs.outline,
      icon: Icons.lock_outline,
    ),
    _ => (
      label: status.replaceAll('_', ' '),
      color: cs.outline,
      icon: Icons.confirmation_number_outlined,
    ),
  };
}

/// Visual metadata for helpdesk ticket priorities.
({String label, Color color, IconData icon}) ticketPriorityMeta(
  String priority,
  ColorScheme cs,
) {
  return switch (priority) {
    'urgent' => (
      label: 'Urgent',
      color: cs.error,
      icon: Icons.priority_high,
    ),
    'high' => (
      label: 'High',
      color: Colors.deepOrange.shade600,
      icon: Icons.keyboard_double_arrow_up,
    ),
    'normal' => (
      label: 'Normal',
      color: cs.primary,
      icon: Icons.remove,
    ),
    'low' => (
      label: 'Low',
      color: cs.outline,
      icon: Icons.keyboard_arrow_down,
    ),
    _ => (
      label: priority,
      color: cs.outline,
      icon: Icons.remove,
    ),
  };
}

/// Visual metadata for safety report statuses.
({String label, Color color, IconData icon}) reportStatusMeta(
  String status,
  ColorScheme cs,
) {
  return switch (status) {
    'Created' || 'created' => (
      label: 'Open',
      color: cs.error,
      icon: Icons.flag,
    ),
    'Resolved' || 'resolved' => (
      label: 'Resolved',
      color: Colors.green.shade600,
      icon: Icons.check_circle_outline,
    ),
    'Rejected' || 'rejected' => (
      label: 'Rejected',
      color: cs.outline,
      icon: Icons.cancel_outlined,
    ),
    _ => (
      label: status,
      color: cs.outline,
      icon: Icons.flag_outlined,
    ),
  };
}

/// Compact human-friendly relative timestamp for helpdesk queues and timelines.
String formatAdminRelativeTime(String? raw, {DateTime? now}) {
  if (raw == null || raw.isEmpty) return '';
  final dt = DateTime.tryParse(raw)?.toUtc();
  if (dt == null) return raw.split('T').first;
  final ref = (now ?? DateTime.now()).toUtc();
  final diff = ref.difference(dt);
  if (diff.isNegative) return raw.split('T').first;
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}

/// Compact semantic pill badge for status, priority, or metadata tags.
class AdminStatusPill extends StatelessWidget {
  const AdminStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.compact = false,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 11 : 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            tr(label),
            style: TextStyle(
              fontSize: compact ? 10 : 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive KPI metric card used in the Admin Overview dashboard.
class AdminStatCard extends StatelessWidget {
  const AdminStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
    this.subtitle,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(Radii.lg),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.lg),
        child: Container(
          width: 196,
          padding: const EdgeInsets.all(Gap.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(Radii.md),
                    ),
                    child: Icon(icon, size: 18, color: accent),
                  ),
                  const Spacer(),
                  if (onTap != null)
                    Icon(
                      Icons.arrow_outward,
                      size: 16,
                      color: cs.onSurfaceVariant,
                    ),
                ],
              ),
              const SizedBox(height: Gap.md),
              Text(
                value,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                  height: 1.0,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                tr(label),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  tr(subtitle!),
                  style: TextStyle(fontSize: 11, color: cs.outline),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
