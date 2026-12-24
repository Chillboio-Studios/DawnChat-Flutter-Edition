import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';
import 'admin_dialog.dart';
import 'admin_base.dart';

/// Admin role editor in the Python-panel dialog language: eyebrow labels,
/// bordered inputs, and the permission matrix inside an ink panel.
Future<void> showAdminRoleDialog(
  BuildContext context, {
  Map<String, dynamic>? role,
  required Future<void> Function() onChanged,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => AdminRoleDialog(role: role, onChanged: onChanged),
  );
}

class AdminRoleDialog extends StatefulWidget {
  const AdminRoleDialog({super.key, this.role, required this.onChanged});
  final Map<String, dynamic>? role;
  final Future<void> Function() onChanged;

  @override
  State<AdminRoleDialog> createState() => _AdminRoleDialogState();
}

class _AdminRoleDialogState extends State<AdminRoleDialog> {
  late final TextEditingController name;
  late final TextEditingController colour;
  late Map<String, bool> perms;
  bool busy = false;
  String? error;

  bool get isNew => widget.role == null;

  @override
  void initState() {
    super.initState();
    name = TextEditingController(text: widget.role?['name'] as String? ?? '');
    colour = TextEditingController(
      text: widget.role?['colour'] as String? ?? '',
    );
    perms = Map<String, bool>.of(
      ((widget.role?['permissions'] as Map?) ?? const {}).map(
        (k, v) => MapEntry('$k', v == true),
      ),
    );
  }

  @override
  void dispose() {
    name.dispose();
    colour.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (name.text.trim().isEmpty) {
      setState(() => error = tr('Role name is required.'));
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final store = context.read<ClientStore>();
      final body = {
        'name': name.text.trim(),
        if (colour.text.trim().isNotEmpty) 'colour': colour.text.trim(),
        'permissions': perms,
      };
      if (isNew) {
        await store.api.post('/admin/roles', body);
      } else {
        await store.api.patch('/admin/roles/${widget.role?['id']}', body);
      }
      await widget.onChanged();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = errorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminDialogShell(
      maxWidth: 560,
      header: AdminDialogHeader(
        title: isNew ? tr('Create role') : tr('Edit role'),
        meta: isNew ? null : 'ID: ${widget.role?['id']}',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const AdminEyebrow('Role identity'),
          const SizedBox(height: 10),
          TextField(
            controller: name,
            enabled: !busy,
            maxLength: 64,
            decoration: adminInputDecoration(tr('Role name')),
          ),
          const SizedBox(height: 4),
          TextField(
            controller: colour,
            enabled: !busy,
            maxLength: 32,
            decoration: adminInputDecoration(
              tr('Colour (optional)'),
              hint: '#a78bfa',
            ),
          ),
          const SizedBox(height: 12),
          const AdminEyebrow('Granted permissions'),
          const SizedBox(height: 8),
          AdminPanel(
            padding: EdgeInsets.zero,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: AdminPermEditor(
                  value: perms,
                  onChanged: (v) => setState(() => perms = v),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AdminActionButton(
                label: tr('Cancel'),
                onPressed: busy ? null : () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 8),
              AdminActionButton(
                label: isNew ? tr('Create') : tr('Save'),
                kind: AdminActionKind.primary,
                busy: busy,
                onPressed: save,
              ),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                style: TextStyle(color: context.cs.error, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
