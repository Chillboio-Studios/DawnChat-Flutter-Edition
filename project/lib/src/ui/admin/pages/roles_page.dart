import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../widgets.dart';
import '../admin_base.dart';
import '../admin_dialog.dart';
import '../role_dialog.dart';

/// Admin role management — named permission collections assignable to staff.
/// All management endpoints are privileged-only, so this whole section keys
/// off `privileged` rather than individual permission grants.
class RolesView extends StatefulWidget {
  const RolesView({super.key});

  @override
  State<RolesView> createState() => _RolesViewState();
}

class _RolesViewState extends State<RolesView> {
  List<Map<String, dynamic>>? _roles;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<ClientStore>().api.get('/admin/roles')
          as Map;
      if (mounted) {
        setState(() {
          _roles = (r['roles'] as List)
              .map((e) => (e as Map).cast<String, dynamic>())
              .toList();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  int _permCount(Map<String, dynamic> role) =>
      ((role['permissions'] as Map?) ?? const {})
          .values
          .where((v) => v == true)
          .length;

  Future<void> _openEditor({Map<String, dynamic>? role}) async {
    await showAdminRoleDialog(context, role: role, onChanged: _load);
  }


  Future<void> _delete(Map<String, dynamic> role) async {
    final count = role['member_count'] as num? ?? 0;
    final confirmed = await adminConfirm(
      context,
      title: tr('Delete role {name}?', {'name': '${role['name']}'}),
      message: count > 0
          ? tr(
              'This role is assigned to {n} staff member(s). Deleting it strips those grants immediately.',
              {'n': count},
            )
          : tr('This cannot be undone.'),
      confirmLabel: tr('Delete'),
    );
    if (!confirmed || !mounted) return;
    try {
      await context.read<ClientStore>().api.delete('/admin/roles/${role['id']}');
      if (mounted) {
        showSnack(context, tr('Role deleted.'));
        _load();
      }
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = _roles;
    if (roles == null || _error != null) {
      return adminEmptyOrError(_error, roles == null, tr('No roles yet.'));
    }
    return AdminListScaffold(
      children: [
        AdminPageHeader(
          title: 'Admin roles',
          subtitle:
              'Assign roles to staff instead of hand-picking permissions per '
              'user. Role permissions stack with direct grants.',
          actions: [
            FilledButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: Text(tr('New role')),
              onPressed: () => _openEditor(),
            ),
          ],
        ),
        for (final role in roles)
          ListTile(
            dense: true,
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: context.cs.surfaceContainerHighest,
              child: Icon(
                Icons.admin_panel_settings_outlined,
                size: 16,
                color: context.cs.primary,
              ),
            ),
            title: Text('${role['name']}'),
            subtitle: Text(
              tr('{p} permission(s) · {m} member(s)', {
                'p': _permCount(role),
                'm': role['member_count'] ?? 0,
              }),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: tr('Edit role'),
                  onPressed: () => _openEditor(role: role),
                ),
                IconButton(
                  icon: Icon(
                    Icons.delete_outline,
                    size: 20,
                    color: context.cs.error,
                  ),
                  tooltip: tr('Delete role'),
                  onPressed: () => _delete(role),
                ),
              ],
            ),
          ),
        if (roles.isEmpty)
          Padding(
            padding: const EdgeInsets.all(Gap.lg),
            child: Text(
              tr('No roles yet — create one to start grouping staff permissions.'),
              style: TextStyle(color: context.cs.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}
