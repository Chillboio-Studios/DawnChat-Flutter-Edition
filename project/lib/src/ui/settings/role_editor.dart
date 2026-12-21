import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../core/css_colour.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../image_cropper.dart';
import '../modals/member_modals.dart';
import '../widgets.dart';
import 'permission_editor.dart';

class RoleEditor extends StatefulWidget {
  const RoleEditor({
    super.key,
    required this.serverId,
    required this.roleId,
    required this.onBack,
  });
  final String serverId, roleId;
  final VoidCallback onBack;
  @override
  State<RoleEditor> createState() => _RoleEditorState();
}

class _RoleEditorState extends State<RoleEditor> {
  late final store = context.read<ClientStore>();
  Map<String, dynamic> get role =>
      (((store.servers[widget.serverId]?['roles'] as Map?)?[widget.roleId]
                  as Map?) ??
              {})
          .cast<String, dynamic>();

  /// Bot/integration user which owns this managed role. The API exposes the
  /// upstream `owner` field; `owner_id` is accepted as a defensive fallback
  /// for normalized rows which accidentally leak through the socket.
  String? get _managedOwnerId {
    final owner = role['owner'] ?? role['owner_id'];
    return owner is String && owner.isNotEmpty ? owner : null;
  }

  bool get _managed => _managedOwnerId != null;

  /// Roles at or above our own highest role can be inspected but not changed.
  /// The synthetic default/everyone editor is not part of the role hierarchy.
  bool get _locked =>
      widget.roleId != 'default' &&
      !store.canManageServerRole(widget.serverId, widget.roleId);

  late final name = TextEditingController(text: role['name'] as String? ?? '');
  late final colour = TextEditingController(
    text: role['colour'] as String? ?? '',
  );
  late bool hoist = role['hoist'] == true;
  late PermissionValue permissions = PermissionValue.from(role['permissions']);
  PickedImage? icon;
  bool removeIcon = false, busy = false;

  @override
  void initState() {
    super.initState();
    final owner = _managedOwnerId;
    if (owner != null && store.users[owner] == null) {
      // Managed roles are normally owned by bot users. They are often present
      // in the member sync already, but fetch the owner so the explanatory
      // banner can use the bot's display name instead of a generic fallback.
      store.fetchUser(owner).then((_) {}, onError: (_) {});
    }
  }

  @override
  void dispose() {
    name.dispose();
    colour.dispose();
    super.dispose();
  }

  void reset() => setState(() {
    name.text = role['name'] as String? ?? '';
    colour.text = role['colour'] as String? ?? '';
    hoist = role['hoist'] == true;
    permissions = PermissionValue.from(role['permissions']);
    icon = null;
    removeIcon = false;
  });

  Future<void> save() async {
    if (_locked) return;
    if (name.text.trim().isEmpty) return;
    if (colour.text.isNotEmpty && parseCssColour(colour.text) == null) {
      showSnack(context, tr('Invalid colour'));
      return;
    }
    setState(() => busy = true);
    try {
      final path = '/servers/${widget.serverId}';
      final canEdit = store.canInServer(widget.serverId, Perm.manageRole);
      if (canEdit) {
        final remove = <String>[];
        final body = <String, dynamic>{
          'name': name.text.trim(),
          'hoist': hoist,
        };
        if (colour.text.trim().isEmpty) {
          remove.add('Colour');
        } else {
          body['colour'] = colour.text.trim();
        }
        if (icon != null) {
          body['icon'] = await store.api.uploadFile(
            'icons',
            icon!.name,
            mimeFromNameSimple(icon!.name),
            icon!.bytes,
          );
        } else if (removeIcon) {
          remove.add('Icon');
        }
        if (remove.isNotEmpty) body['remove'] = remove;
        final response = await store.api.patch(
          '$path/roles/${widget.roleId}',
          body,
        );
        role.addAll({'name': name.text.trim(), 'hoist': hoist});
        role['colour'] = colour.text.trim().isEmpty ? null : colour.text.trim();
        if (removeIcon) role.remove('icon');
        if (response is Map) role.addAll(response.cast<String, dynamic>());
      }
      if (store.canInServer(widget.serverId, Perm.managePermissions)) {
        await store.api.put('$path/permissions/${widget.roleId}', {
          'permissions': permissions.payload,
        });
        role['permissions'] = permissions.cached;
      }
      store.refresh();
      if (mounted) showSnack(context, tr('Saved'));
    } catch (error) {
      if (mounted) showSnack(context, errorText(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Roles are hierarchical: lower [rank] = more powerful = higher in the list.
  int get _position {
    final all =
        (((store.servers[widget.serverId]?['roles'] as Map?) ?? const {})
                .cast<String, dynamic>())
            .keys
            .toList();
    all.sort((a, b) {
      final ra =
          (((store.servers[widget.serverId]?['roles'] as Map)[a] as Map)['rank']
              as num?) ??
          0;
      final rb =
          (((store.servers[widget.serverId]?['roles'] as Map)[b] as Map)['rank']
              as num?) ??
          0;
      return ra.compareTo(rb);
    });
    final i = all.indexOf(widget.roleId);
    return i < 0 ? 0 : i + 1;
  }

  @override
  Widget build(BuildContext context) {
    final locked = _locked;
    final canEdit =
        store.canInServer(widget.serverId, Perm.manageRole) &&
        !locked &&
        !busy;
    final canPermissions =
        store.canInServer(widget.serverId, Perm.managePermissions) &&
        !locked &&
        !busy;
    final managedOwner = _managedOwnerId;
    final managedName = managedOwner == null
        ? null
        : store.user(managedOwner) == null
        ? tr('a bot')
        : store.displayName(managedOwner, server: widget.serverId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        TextButton.icon(
          onPressed: widget.onBack,
          icon: const Icon(Icons.arrow_back),
          label: Text(tr('Roles')),
        ),
        if (widget.roleId != 'default')
          Text(
            'Hierarchy position: $_position',
            style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant),
          ),
        if (locked)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 20,
                  color: context.cs.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    tr(
                      "You can't edit this role because it's at or above your highest role.",
                    ),
                    style: TextStyle(color: context.cs.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        if (_managed)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.cs.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.smart_toy_outlined,
                  size: 20,
                  color: context.cs.onSecondaryContainer,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('Managed role'),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: context.cs.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tr(
                          'This role is managed by {name} and can\'t be deleted. It goes away when the bot is kicked or deleted.',
                          {'name': managedName},
                        ),
                        style: TextStyle(
                          fontSize: 13,
                          color: context.cs.onSecondaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        TextField(
          controller: name,
          enabled: canEdit,
          maxLength: 32,
          decoration: InputDecoration(labelText: tr('Role Name')),
        ),
        Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color:
                    parseCssColour(colour.text) ??
                    Theme.of(context).colorScheme.outline,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: colour,
                enabled: canEdit,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: tr('Role Colour')),
              ),
            ),
            IconButton(
              tooltip: tr('Reset'),
              onPressed: canEdit ? () => setState(() => colour.clear()) : null,
              icon: const Icon(Icons.restart_alt),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: canEdit
                  ? () async {
                      final picked = await pickImageForUpload(
                        context,
                        shape: CropShape.rect,
                        name: 'icon',
                      );
                      if (mounted && picked != null) {
                        setState(() {
                          icon = picked;
                          removeIcon = false;
                        });
                      }
                    }
                  : null,
              icon: const Icon(Icons.upload),
              label: Text(icon?.name ?? tr('Role Icon')),
            ),
            if (role['icon'] != null || icon != null)
              IconButton(
                tooltip: tr('Remove'),
                onPressed: canEdit
                    ? () => setState(() {
                        icon = null;
                        removeIcon = true;
                      })
                    : null,
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        Material(
          color: Colors.transparent,
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Hoist Role')),
            subtitle: Text(
              tr('Display users with this role separately in the member list'),
            ),
            value: hoist,
            onChanged: canEdit ? (next) => setState(() => hoist = next) : null,
          ),
        ),
        const Divider(),
        PermissionEditor(
          value: permissions,
          // Role permissions are binary: granted or neutral — the tri-state
          // deny/neutral/allow control is for channel overrides only.
          overrides: false,
          // Administrator is role-only; the default/everyone editor writes
          // the server default permissions endpoint, which rejects it.
          showAdministrator: widget.roleId != 'default',
          enabled: canPermissions,
          availablePermissions: store.serverPermissionKeys(widget.serverId),
          onChanged: (next) => setState(() => permissions = next),
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: busy || locked ? null : reset,
              child: Text(tr('Reset')),
            ),
            FilledButton(
              onPressed: canEdit || canPermissions ? save : null,
              child: Text(tr('Save')),
            ),
            IconButton(
              tooltip: tr('Copy role ID'),
              onPressed: () => copyText(context, widget.roleId),
              icon: const Icon(Icons.copy),
            ),
            // Upstream role editor entry point for the view-as-role preview.
            // The default/everyone editor previews with no roles at all.
            if (store.canPreviewRole(
              widget.serverId,
              widget.roleId == 'default' ? null : widget.roleId,
            ))
              IconButton(
                tooltip: tr('View server as role'),
                icon: const Icon(Icons.visibility_outlined),
                onPressed: () {
                  store.setViewAs(
                    widget.serverId,
                    widget.roleId == 'default'
                        ? const <String>[]
                        : [widget.roleId],
                  );
                  // The settings page becomes read-only during the preview;
                  // close it so the channel list and banner show instead.
                  Navigator.of(context, rootNavigator: true).maybePop();
                },
              ),
            if (!_managed && !locked)
              IconButton(
                tooltip: tr('Delete Role'),
                icon: const Icon(Icons.delete_outline),
                onPressed: canEdit
                    ? () async {
                        if (!await confirm(
                          context,
                          tr('Delete Role'),
                          name.text,
                          action: tr('Delete'),
                        )) {
                          return;
                        }
                        try {
                          await store.api.delete(
                            '/servers/${widget.serverId}/roles/${widget.roleId}',
                          );
                          (store.servers[widget.serverId]!['roles'] as Map)
                              .remove(widget.roleId);
                          store.refresh();
                          widget.onBack();
                        } catch (error) {
                          if (context.mounted) {
                            showSnack(context, errorText(error));
                          }
                        }
                      }
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}
