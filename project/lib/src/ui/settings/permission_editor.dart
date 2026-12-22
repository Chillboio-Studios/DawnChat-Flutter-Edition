import 'package:material_ui/material_ui.dart';

import '../../core/i18n.dart';
import '../widgets.dart';

enum PermissionChoice { deny, neutral, allow }

/// Sparse permission override/grant state matching the wire format:
/// true = allow (or granted), false = deny, absent = inherit/not granted.
class PermissionValue {
  const PermissionValue(this.map);
  factory PermissionValue.from(Object? value) {
    final out = <String, bool>{};
    if (value is Map) {
      value.forEach((key, v) {
        if (key is String && v is bool) out[key] = v;
      });
    }
    return PermissionValue(out);
  }
  final Map<String, bool> map;

  PermissionChoice choice(String key) {
    final v = map[key];
    return v == true
        ? PermissionChoice.allow
        : v == false
        ? PermissionChoice.deny
        : PermissionChoice.neutral;
  }

  PermissionValue change(String key, PermissionChoice choice) {
    final next = Map<String, bool>.of(map);
    if (choice == PermissionChoice.allow) {
      next[key] = true;
    } else if (choice == PermissionChoice.deny) {
      next[key] = false;
    } else {
      next.remove(key);
    }
    return PermissionValue(next);
  }

  /// Wire body for the permissions endpoints.
  Map<String, bool> get payload => Map.of(map);

  /// Local-state mirror of the same sparse map.
  Map<String, bool> get cached => Map.of(map);
}

const administratorPermissionKey = 'com.dawnchat.permissions.Administrator';

const permissionEntries = <(String, String)>[
  ('Administrator', administratorPermissionKey),
  ('Manage Channel', 'com.dawnchat.permissions.ManageChannel'),
  ('Manage Server', 'com.dawnchat.permissions.ManageServer'),
  ('Manage Permissions', 'com.dawnchat.permissions.ManagePermissions'),
  ('Manage Roles', 'com.dawnchat.permissions.ManageRole'),
  ('Manage Customisation', 'com.dawnchat.permissions.ManageCustomisation'),
  ('Kick Members', 'com.dawnchat.permissions.KickMembers'),
  ('Ban Members', 'com.dawnchat.permissions.BanMembers'),
  ('Timeout Members', 'com.dawnchat.permissions.TimeoutMembers'),
  ('Assign Roles', 'com.dawnchat.permissions.AssignRoles'),
  ('Change Nickname', 'com.dawnchat.permissions.ChangeNickname'),
  ('Manage Nicknames', 'com.dawnchat.permissions.ManageNicknames'),
  ('Change Avatar', 'com.dawnchat.permissions.ChangeAvatar'),
  ('Remove Avatars', 'com.dawnchat.permissions.RemoveAvatars'),
  ('View Channel', 'com.dawnchat.permissions.ViewChannel'),
  ('Read Message History', 'com.dawnchat.permissions.ReadMessageHistory'),
  ('Send Messages', 'com.dawnchat.permissions.SendMessage'),
  ('Manage Messages', 'com.dawnchat.permissions.ManageMessages'),
  ('Manage Webhooks', 'com.dawnchat.permissions.ManageWebhooks'),
  ('Invite Others', 'com.dawnchat.permissions.InviteOthers'),
  ('Send Embeds', 'com.dawnchat.permissions.SendEmbeds'),
  ('Upload Files', 'com.dawnchat.permissions.UploadFiles'),
  ('Masquerade', 'com.dawnchat.permissions.Masquerade'),
  ('React', 'com.dawnchat.permissions.React'),
  ('Bypass Slowmode', 'com.dawnchat.permissions.BypassSlowmode'),
  ('Connect', 'com.dawnchat.permissions.Connect'),
  ('Speak', 'com.dawnchat.permissions.Speak'),
  ('Video', 'com.dawnchat.permissions.Video'),
  ('Mute Members', 'com.dawnchat.permissions.MuteMembers'),
  ('Deafen Members', 'com.dawnchat.permissions.DeafenMembers'),
  ('Move Members', 'com.dawnchat.permissions.MoveMembers'),
  ('Listen', 'com.dawnchat.permissions.Listen'),
  ('Mention Everyone', 'com.dawnchat.permissions.MentionEveryone'),
  ('Mention Roles', 'com.dawnchat.permissions.MentionRoles'),
  ('View Audit Logs', 'com.dawnchat.permissions.ViewAuditLogs'),
  ('Use External Emojis', 'com.dawnchat.permissions.UseExternalEmojis'),
  ('Share Screen', 'com.dawnchat.permissions.ShareScreen'),
  ('Share Camera', 'com.dawnchat.permissions.ShareCamera'),
  ('Disconnect Members', 'com.dawnchat.permissions.DisconnectMembers'),
];

/// Whether a permission key is relevant in a channel-only context
/// (matches the old positional filter: ManageChannel, ManagePermissions,
/// and everything from ViewChannel onward).
bool _channelRelevant(String key) {
  const serverOnly = {
    'com.dawnchat.permissions.ManageServer',
    'com.dawnchat.permissions.ManageRole',
    'com.dawnchat.permissions.ManageCustomisation',
    'com.dawnchat.permissions.KickMembers',
    'com.dawnchat.permissions.BanMembers',
    'com.dawnchat.permissions.TimeoutMembers',
    'com.dawnchat.permissions.AssignRoles',
    'com.dawnchat.permissions.ChangeNickname',
    'com.dawnchat.permissions.ManageNicknames',
    'com.dawnchat.permissions.ChangeAvatar',
    'com.dawnchat.permissions.RemoveAvatars',
  };
  return !serverOnly.contains(key);
}

class PermissionEditor extends StatelessWidget {
  const PermissionEditor({
    super.key,
    required this.value,
    required this.onChanged,
    this.overrides = true,
    this.server = true,
    this.enabled = true,
    this.availablePermissions,
    this.showAdministrator = false,
  });
  final PermissionValue value;
  final ValueChanged<PermissionValue> onChanged;
  final bool overrides, server, enabled;

  /// Permission keys the editor user personally holds. When supplied, rows
  /// for any other key are visible but read-only so a user cannot grant or
  /// override permissions they do not themselves have.
  final Set<String>? availablePermissions;

  /// Administrator is grantable on roles only — the backend rejects it on
  /// server default permissions and every channel override path, so only the
  /// role editor opts in.
  final bool showAdministrator;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final entry in permissionEntries)
        if ((server || _channelRelevant(entry.$2)) &&
            (showAdministrator || entry.$2 != administratorPermissionKey))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final entryEnabled =
                    enabled &&
                    (availablePermissions == null ||
                        availablePermissions!.contains(entry.$2));
                final control = overrides
                    ? SegmentedButton<PermissionChoice>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: PermissionChoice.deny,
                            icon: const Icon(Icons.close),
                            tooltip: tr('Deny'),
                          ),
                          ButtonSegment(
                            value: PermissionChoice.neutral,
                            icon: const Icon(Icons.remove),
                            tooltip: tr('Neutral'),
                          ),
                          ButtonSegment(
                            value: PermissionChoice.allow,
                            icon: const Icon(Icons.check),
                            tooltip: tr('Allow'),
                          ),
                        ],
                        selected: {value.choice(entry.$2)},
                        onSelectionChanged: entryEnabled
                            ? (choice) => onChanged(
                                value.change(entry.$2, choice.single),
                              )
                            : null,
                      )
                    : Switch(
                        value: value.choice(entry.$2) == PermissionChoice.allow,
                        onChanged: entryEnabled
                            ? (allow) => onChanged(
                                value.change(
                                  entry.$2,
                                  allow
                                      ? PermissionChoice.allow
                                      : PermissionChoice.neutral,
                                ),
                              )
                            : null,
                      );
                final label = Text(tr(entry.$1));
                if (constraints.maxWidth < 360 && overrides) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [label, control],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: label),
                    control,
                  ],
                );
              },
            ),
          ),
    ],
  );
}

class PermissionSettings extends StatefulWidget {
  const PermissionSettings({
    super.key,
    required this.initial,
    required this.onSave,
    this.overrides = true,
    this.server = true,
    this.availablePermissions,
    this.enabled = true,
    this.showAdministrator = false,
  });
  final Object? initial;
  final Future<void> Function(PermissionValue) onSave;
  final bool overrides, server, enabled;
  final Set<String>? availablePermissions;

  /// Forwarded to [PermissionEditor.showAdministrator] — opt in only where
  /// administrator is a legitimate grant (roles, bot default permissions).
  final bool showAdministrator;
  @override
  State<PermissionSettings> createState() => _PermissionSettingsState();
}

class _PermissionSettingsState extends State<PermissionSettings> {
  late PermissionValue value = PermissionValue.from(widget.initial);
  bool busy = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      PermissionEditor(
        value: value,
        overrides: widget.overrides,
        server: widget.server,
        enabled: widget.enabled && !busy,
        availablePermissions: widget.availablePermissions,
        showAdministrator: widget.showAdministrator,
        onChanged: (next) => setState(() => value = next),
      ),
      Row(
        children: [
          TextButton(
            onPressed: busy || !widget.enabled
                ? null
                : () => setState(
                    () => value = PermissionValue.from(widget.initial),
                  ),
            child: Text(tr('Reset')),
          ),
          FilledButton(
            onPressed: busy || !widget.enabled
                ? null
                : () async {
                    setState(() => busy = true);
                    try {
                      await widget.onSave(value);
                      if (context.mounted) showSnack(context, tr('Saved'));
                    } catch (error) {
                      if (context.mounted) showSnack(context, errorText(error));
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
            child: Text(tr('Save permissions')),
          ),
        ],
      ),
    ],
  );
}
