import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import 'changelog_admin.dart';
import 'pages/announce_page.dart';
import 'pages/audit_page.dart';
import 'pages/ban_records_page.dart';
import 'pages/bans_page.dart';
import 'pages/bots_page.dart';
import 'pages/content_page.dart';
import 'pages/deleted_page.dart';
import 'pages/diagnostics_page.dart';
import 'pages/disabled_page.dart';
import 'pages/discover_page.dart';
import 'pages/history_page.dart';
import 'pages/legal_page.dart';
import 'pages/lookup_page.dart';
import 'pages/overview_page.dart';
import 'pages/policy_page.dart';
import 'pages/reports_page.dart';
import 'pages/servers_page.dart';
import 'pages/staff_page.dart';
import 'pages/strikes_page.dart';
import 'pages/tickets_page.dart';
import 'pages/users_page.dart';
import 'pages/roles_page.dart';

/// Platform admin panel — helpdesk-first shell with live queue badges,
/// quick ID lookup, and permission-gated grouped navigation.
///
/// Deep links: `/admin?s=<section>&uid=<user>&rid=<report>&tid=<ticket>&id=<lookup>`
class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

typedef _Section = ({
  String id,
  String title,
  IconData icon,
  bool Function(ClientStore) visible,
  Widget Function(Map<String, String> qp) build,
});

final List<({String? group, List<_Section> sections})> _navGroups = [
  (
    group: null,
    sections: [
      (
        id: 'overview',
        title: 'Overview',
        icon: Icons.dashboard_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminViewAudit),
        build: (_) => const OverviewView(),
      ),
    ],
  ),
  (
    group: 'Helpdesk & Safety',
    sections: [
      (
        id: 'tickets',
        title: 'Tickets',
        icon: Icons.support_agent_outlined,
        visible: (s) =>
            s.canAdmin(ClientStore.adminViewTickets) ||
            s.canAdmin(ClientStore.adminManageTickets),
        build: (qp) => TicketsView(focusTicketId: qp['tid']),
      ),
      (
        id: 'reports',
        title: 'Reports',
        icon: Icons.flag_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminViewReports),
        build: (qp) => ReportsView(focusReportId: qp['rid']),
      ),
      (
        id: 'strikes',
        title: 'Strikes',
        icon: Icons.gavel_outlined,
        visible: (s) =>
            s.canAdmin(ClientStore.adminViewReports) ||
            s.canAdmin(ClientStore.adminManageReports),
        build: (_) => const StrikesView(),
      ),
      (
        id: 'bans',
        title: 'Bans',
        icon: Icons.block_outlined,
        visible: (s) =>
            s.canAdmin(ClientStore.adminViewUsers) &&
            s.canAdmin(ClientStore.adminBanUsers),
        build: (_) => const BansView(),
      ),
      (
        id: 'ban_records',
        title: 'Ban Records',
        icon: Icons.list_alt_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminBanUsers),
        build: (_) => const BanRecordsView(),
      ),
      (
        id: 'content',
        title: 'Content',
        icon: Icons.forum_outlined,
        visible: (s) =>
            s.canAdmin(ClientStore.adminViewReports) ||
            s.canAdmin(ClientStore.adminManageReports),
        build: (_) => const ContentModView(),
      ),
    ],
  ),
  (
    group: 'People',
    sections: [
      (
        id: 'users',
        title: 'Users',
        icon: Icons.people_outline,
        visible: (s) => s.canAdmin(ClientStore.adminViewUsers),
        build: (qp) => UsersView(focusUserId: qp['uid']),
      ),
      (
        id: 'staff',
        title: 'Staff',
        icon: Icons.badge_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminEditUsers),
        build: (qp) => StaffView(focusUserId: qp['uid']),
      ),
      (
        id: 'roles',
        title: 'Roles',
        icon: Icons.admin_panel_settings_outlined,
        visible: (s) => s.me?['privileged'] == true,
        build: (_) => const RolesView(),
      ),
      (
        id: 'disabled',
        title: 'Disabled',
        icon: Icons.pause_circle_outline,
        visible: (s) => s.canAdmin(ClientStore.adminViewUsers),
        build: (qp) => DisabledView(focusUserId: qp['uid']),
      ),
      (
        id: 'deleted',
        title: 'Deleted',
        icon: Icons.person_off_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminViewUsers),
        build: (qp) => DeletedView(focusUserId: qp['uid']),
      ),
      (
        id: 'lookup',
        title: 'Lookup',
        icon: Icons.search_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminViewUsers),
        build: (qp) => LookupView(
          key: ValueKey('lookup-${qp['id'] ?? ''}'),
          initialId: qp['id'],
        ),
      ),
    ],
  ),
  (
    group: 'Platform',
    sections: [
      (
        id: 'servers',
        title: 'Servers',
        icon: Icons.dns_outlined,
        visible: (s) =>
            s.canAdmin(ClientStore.adminViewServers) ||
            s.canAdmin(ClientStore.adminEditServers),
        build: (_) => const ServersView(),
      ),
      (
        id: 'bots',
        title: 'Bots',
        icon: Icons.smart_toy_outlined,
        visible: (s) =>
            s.canAdmin(ClientStore.adminViewBots) ||
            s.canAdmin(ClientStore.adminManageBots),
        build: (_) => const BotsView(),
      ),
      (
        id: 'discover',
        title: 'Discover',
        icon: Icons.explore_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminManageDiscover),
        build: (_) => const DiscoverView(),
      ),
    ],
  ),
  (
    group: 'System',
    sections: [
      (
        id: 'audit',
        title: 'Audit Log',
        icon: Icons.history,
        visible: (s) => s.canAdmin(ClientStore.adminViewAudit),
        build: (_) => const AuditView(),
      ),
      (
        id: 'history',
        title: 'History',
        icon: Icons.manage_history_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminViewAudit),
        build: (_) => const HistoryView(),
      ),
      (
        id: 'legal',
        title: 'Legal',
        icon: Icons.gavel,
        visible: (s) => s.canAdmin(ClientStore.adminManageLegal),
        build: (_) => const LegalView(),
      ),
      (
        id: 'diagnostics',
        title: 'Diagnostics',
        icon: Icons.monitor_heart_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminViewDiagnostics),
        build: (_) => const DiagnosticsView(),
      ),
    ],
  ),
  (
    group: 'Broadcast',
    sections: [
      (
        id: 'announce',
        title: 'Announce',
        icon: Icons.campaign,
        visible: (s) => s.canAdmin(ClientStore.adminBroadcast),
        build: (_) => const AnnounceView(),
      ),
      (
        id: 'changelogs',
        title: 'Changelogs',
        icon: Icons.campaign_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminManageChangelogs),
        build: (_) => const ChangelogsView(),
      ),
      (
        id: 'policy',
        title: 'Policy',
        icon: Icons.gavel_outlined,
        visible: (s) => s.canAdmin(ClientStore.adminManageLegal),
        build: (_) => const PolicyView(),
      ),
    ],
  ),
];

class _AdminPageState extends State<AdminPage> {
  String? _sectionOverride;
  final TextEditingController _quickLookup = TextEditingController();
  Map<String, dynamic>? _counts;

  @override
  void initState() {
    super.initState();
    _loadSidebarCounts();
  }

  @override
  void dispose() {
    _quickLookup.dispose();
    super.dispose();
  }

  Future<void> _loadSidebarCounts() async {
    final store = context.read<ClientStore>();
    if (!store.canAdmin(ClientStore.adminViewAudit)) return;
    try {
      final stats = await store.api.get('/admin/overview') as Map;
      if (mounted) {
        setState(() => _counts = stats.cast<String, dynamic>());
      }
    } catch (_) {
      // Non-critical sidebar badges; ignore failures quietly.
    }
  }

  void _selectSection(String id) {
    setState(() => _sectionOverride = id);
    context.goPath('/admin?s=$id');
  }

  void _submitQuickLookup(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;
    _quickLookup.clear();
    setState(() => _sectionOverride = 'lookup');
    context.goPath('/admin?s=lookup&id=${Uri.encodeQueryComponent(q)}');
  }

  ({int count, bool urgent})? _badgeFor(String sectionId) {
    final c = _counts;
    if (c == null) return null;
    if (sectionId == 'reports') {
      final n = (c['open_reports'] as num?)?.toInt() ?? 0;
      return n > 0 ? (count: n, urgent: true) : null;
    }
    if (sectionId == 'tickets') {
      final open = (c['open_tickets'] as num?)?.toInt() ?? 0;
      final prog = (c['in_progress_tickets'] as num?)?.toInt() ?? 0;
      final urgent = (c['urgent_tickets'] as num?)?.toInt() ?? 0;
      final unassigned = (c['unassigned_tickets'] as num?)?.toInt() ?? 0;
      final total = open + prog;
      if (total <= 0) return null;
      return (count: total, urgent: urgent > 0 || unassigned > 0);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final phone =
        screenClassOf(MediaQuery.sizeOf(context)) == ScreenClass.phone;
    final qp = GoRouterState.of(context).uri.queryParameters;

    final groups = <(String?, List<_Section>)>[
      for (final g in _navGroups)
        (
          g.group,
          [for (final s in g.sections) if (s.visible(store)) s],
        ),
    ].where((g) => g.$2.isNotEmpty).toList();
    final visible = [for (final g in groups) ...g.$2];

    if (visible.isEmpty) {
      return Scaffold(
        body: Center(
          child: Text(
            tr('You do not have permission to access the admin panel.'),
          ),
        ),
      );
    }

    final requested = qp['s'] ?? _sectionOverride;
    final section = visible.any((s) => s.id == requested)
        ? requested!
        : visible.first.id;
    final current = visible.firstWhere((s) => s.id == section);
    final body = current.build(qp);

    if (phone) {
      return Scaffold(
        appBar: AppBar(
          title: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: section,
              isDense: true,
              items: [
                for (final g in groups)
                  for (final s in g.$2)
                    DropdownMenuItem(value: s.id, child: Text(tr(s.title))),
              ],
              onChanged: (v) {
                if (v != null) _selectSection(v);
              },
            ),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.goPath('/app'),
          ),
        ),
        body: SafeArea(child: body),
      );
    }

    return Scaffold(
      body: Row(
        children: [
          Container(
            width: 244,
            color: cs.surfaceContainerLowest,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Gap.md,
                    Gap.md,
                    Gap.sm,
                    Gap.sm,
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(Radii.md),
                        ),
                        child: Icon(
                          Icons.admin_panel_settings_outlined,
                          size: 18,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: Gap.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('DawnChat Admin'),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              tr('Helpdesk & Safety'),
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: tr('Back to app'),
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => context.goPath('/app'),
                      ),
                    ],
                  ),
                ),
                if (store.canAdmin(ClientStore.adminViewUsers))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Gap.md,
                      0,
                      Gap.md,
                      Gap.sm,
                    ),
                    child: TextField(
                      controller: _quickLookup,
                      textInputAction: TextInputAction.search,
                      onSubmitted: _submitQuickLookup,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: tr('Jump to ID...'),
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
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Gap.sm,
                      vertical: Gap.sm,
                    ),
                    children: [
                      for (final g in groups) ...[
                        if (g.$1 != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                            child: Text(
                              tr(g.$1!).toUpperCase(),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.7,
                                color: cs.outline,
                              ),
                            ),
                          ),
                        for (final s in g.$2)
                          _AdminNavTile(
                            icon: s.icon,
                            title: tr(s.title),
                            selected: section == s.id,
                            badge: _badgeFor(s.id),
                            onTap: () => _selectSection(s.id),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Container(
              color: cs.surface,
              child: body,
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminNavTile extends StatelessWidget {
  const _AdminNavTile({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;
  final ({int count, bool urgent})? badge;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final fg = selected ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Material(
        color: selected ? cs.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Radii.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? cs.onSecondaryContainer : cs.onSurface,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: badge!.urgent ? cs.error : cs.primary,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${badge!.count}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: badge!.urgent ? cs.onError : cs.onPrimary,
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
