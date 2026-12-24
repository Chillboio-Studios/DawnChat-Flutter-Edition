import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../theme/tokens.dart';
import '../net_image.dart';
import '../widgets.dart';
import 'admin_base.dart';
import 'admin_dialog.dart';

bool adminUserIsBanned(Map<String, dynamic> u) =>
    ((u['flags'] as Map?) ?? const {})['com.dawnchat.flags.Banned'] == true;

bool adminUserIsDisabled(Map<String, dynamic> u) {
  final f = (u['flags'] as Map?) ?? const {};
  return f['com.dawnchat.flags.SuspendedUntil'] == true ||
      f['com.dawnchat.flags.Deleted'] == true ||
      u['disabled'] == true ||
      u['suspended_until'] != null;
}

/// Tabbed user editor copying the Python temp panel's user dialog: avatar
/// header with status tags, then Identity / Profile image / Badges / Access /
/// Safety strikes / Log in as user / Platform ban tabs, each with its own
/// scoped save rather than one monolithic form.
Future<void> showAdminUserDialog(
  BuildContext context,
  Map<String, dynamic> user, {
  required Future<void> Function() onChanged,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => AdminUserDialog(user: user, onChanged: onChanged),
  );
}

class AdminUserDialog extends StatefulWidget {
  const AdminUserDialog({super.key, required this.user, required this.onChanged});
  final Map<String, dynamic> user;
  final Future<void> Function() onChanged;

  @override
  State<AdminUserDialog> createState() => _AdminUserDialogState();
}

class _AdminUserDialogState extends State<AdminUserDialog> {
  late final TextEditingController displayName;
  late final TextEditingController username;
  late final TextEditingController discriminator;
  late final TextEditingController banReason;
  late Map<String, bool> badges;
  late Map<String, bool> perms;
  late bool privileged;
  late bool banned;
  late bool disabled;
  late bool avatarExists;

  String tab = 'Identity';
  bool busy = false;
  String? error;
  String? notice;

  String get userId => '${widget.user['_id']}';

  @override
  void initState() {
    super.initState();
    final u = widget.user;
    displayName = TextEditingController(text: u['display_name'] as String? ?? '');
    username = TextEditingController(text: u['username'] as String? ?? '');
    discriminator = TextEditingController(text: u['discriminator'] as String? ?? '');
    banReason = TextEditingController();
    badges = Map<String, bool>.of(
      ((u['badges'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', v == true)),
    );
    perms = Map<String, bool>.of(
      ((u['admin_permissions'] as Map?) ?? const {})
          .map((k, v) => MapEntry('$k', v == true)),
    );
    privileged = u['privileged'] == true;
    banned = adminUserIsBanned(u);
    disabled = adminUserIsDisabled(u);
    avatarExists = u['avatar'] != null;
  }

  @override
  void dispose() {
    displayName.dispose();
    username.dispose();
    discriminator.dispose();
    banReason.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action, {String? doneNotice}) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await action();
      await widget.onChanged();
      if (!mounted) return;
      setState(() {
        busy = false;
        notice = doneNotice;
      });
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
    final store = context.read<ClientStore>();
    final u = widget.user;
    final canEdit = store.canAdmin(ClientStore.adminEditUsers);
    final canBan = store.canAdmin(ClientStore.adminBanUsers);
    final canImpersonate = store.canAdmin(ClientStore.adminImpersonateUsers);
    final isPrivilegedActor = store.me?['privileged'] == true;
    final isSelf = userId == store.userId;

    final tabs = <String>[
      'Identity',
      'Profile image',
      if (canEdit) 'Badges',
      if (canEdit) 'Access',
      'Safety strikes',
      if (canImpersonate && !isSelf) 'Log in as user',
      if (canBan) 'Platform ban',
    ];
    if (!tabs.contains(tab)) tab = tabs.first;

    final avatarUrl = avatarExists
        ? store.api.fileUrl('avatars', u['avatar'] as Map?, width: 128)
        : null;

    return AdminDialogShell(
      header: AdminDialogHeader(
        title: u['display_name'] as String? ?? u['username'] as String? ?? '',
        meta: '@${u['username']}#${u['discriminator']} · $userId',
        avatar: AdminAvatar(
          url: avatarUrl,
          initials: (u['username'] as String? ?? '?'),
        ),
        tags: [
          if (disabled || banned)
            AdminTag.danger('disabled: true')
          else
            AdminTag.good('disabled: false'),
          if (privileged) AdminTag.admin('privileged: true'),
          if (badges.values.any((v) => v))
            AdminTag.badge('badges: ${badges.values.where((v) => v).length}'),
        ],
      ),
      tabs: AdminTabs(
        tabs: tabs,
        active: tab,
        onSelect: (t) => setState(() {
          tab = t;
          error = null;
          notice = null;
        }),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          _tabBody(store, canEdit, canBan, isPrivilegedActor),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                error!,
                style: TextStyle(color: context.cs.error, fontSize: 12),
              ),
            ),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                notice!,
                style: const TextStyle(color: Color(0xFFA9EAC4), fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tabBody(
    ClientStore store,
    bool canEdit,
    bool canBan,
    bool isPrivilegedActor,
  ) {
    switch (tab) {
      case 'Profile image':
        return _avatarTab(store, canEdit);
      case 'Badges':
        return _badgesTab(store);
      case 'Access':
        return _accessTab(store, isPrivilegedActor);
      case 'Safety strikes':
        return UserStanding(userId: userId);
      case 'Log in as user':
        return _loginTab(store);
      case 'Platform ban':
        return _banTab(store);
      default:
        return _identityTab(store, canEdit, isPrivilegedActor);
    }
  }

  // -- Identity ---------------------------------------------------------------

  Widget _identityTab(ClientStore store, bool canEdit, bool isPrivilegedActor) {
    if (!canEdit) {
      final u = widget.user;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AdminEyebrow('Account identity'),
          const SizedBox(height: 10),
          Text('${u['display_name'] ?? ''}'),
          Text(
            'Badges: ${badges.values.where((v) => v).length} · '
            'Admin perms: ${perms.values.where((v) => v).length}',
            style: const TextStyle(fontSize: 12),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminEyebrow('Update account handle & discriminator'),
        const SizedBox(height: 10),
        TextField(
          controller: displayName,
          maxLength: 200,
          decoration: adminInputDecoration(tr('Display Name')),
        ),
        if (isPrivilegedActor) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: username,
                  maxLength: 32,
                  decoration: adminInputDecoration(tr('Username')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: discriminator,
                  maxLength: 4,
                  decoration: adminInputDecoration(tr('Discriminator')),
                ),
              ),
            ],
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              tr('Handle edits require a privileged administrator.'),
              style: TextStyle(fontSize: 12, color: context.cs.onSurfaceVariant),
            ),
          ),
        const SizedBox(height: 14),
        AdminActionButton(
          label: tr('Save handle'),
          kind: AdminActionKind.primary,
          busy: busy,
          onPressed: () => run(() async {
            final u = widget.user;
            if (isPrivilegedActor &&
                (username.text != u['username'] ||
                    discriminator.text != u['discriminator'])) {
              await store.api.patch('/admin/users/$userId/identity', {
                if (username.text != u['username']) 'username': username.text,
                if (discriminator.text != u['discriminator'])
                  'discriminator': discriminator.text,
              });
            }
            if (displayName.text != (u['display_name'] as String? ?? '')) {
              await store.api.patch('/admin/users/$userId', {
                'display_name': displayName.text,
              });
            }
          }, doneNotice: tr('Identity saved.')),
        ),
      ],
    );
  }

  // -- Profile image ----------------------------------------------------------

  Widget _avatarTab(ClientStore store, bool canEdit) {
    final u = widget.user;
    final url = avatarExists
        ? store.api.fileUrl('avatars', u['avatar'] as Map?, width: 192)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminEyebrow('Profile image moderation'),
        const SizedBox(height: 10),
        if (url != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(36),
            child: NetImage(url, width: 72, height: 72, fit: BoxFit.cover),
          )
        else
          Text(
            tr('This user has no custom avatar.'),
            style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 13),
          ),
        if (url != null && canEdit) ...[
          const SizedBox(height: 14),
          AdminActionButton(
            label: tr('Delete profile image'),
            kind: AdminActionKind.danger,
            busy: busy,
            onPressed: () => run(() async {
              await store.api.delete('/admin/users/$userId/avatar');
              avatarExists = false;
            }, doneNotice: tr('Profile image deleted.')),
          ),
        ],
      ],
    );
  }

  // -- Badges -----------------------------------------------------------------

  Widget _badgesTab(ClientStore store) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminEyebrow('User badges'),
        const SizedBox(height: 10),
        AdminBadgeEditor(
          value: badges,
          enabled: !busy,
          onChanged: (v) => setState(() => badges = v),
        ),
        const SizedBox(height: 14),
        AdminActionButton(
          label: tr('Save badges'),
          kind: AdminActionKind.primary,
          busy: busy,
          onPressed: () => run(() async {
            await store.api.patch('/admin/users/$userId', {'badges': badges});
          }, doneNotice: tr('Badges saved.')),
        ),
      ],
    );
  }

  // -- Access -----------------------------------------------------------------

  Widget _accessTab(ClientStore store, bool isPrivilegedActor) {
    final canGrantAccess = isPrivilegedActor;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminEyebrow('Administrative access'),
        const SizedBox(height: 10),
        AdminToggleList(
          children: [
            AdminToggleRow(
              label: 'Privileged',
              description:
                  'Full admin access — bypasses every permission check',
              enabled: canGrantAccess && !busy,
              value: privileged,
              onChanged: (v) => setState(() => privileged = v),
            ),
          ],
        ),
        AdminPermEditor(
          value: perms,
          enabled: canGrantAccess && !busy,
          onChanged: (v) => setState(() => perms = v),
        ),
        const SizedBox(height: 10),
        AdminActionButton(
          label: tr('Save access'),
          kind: AdminActionKind.primary,
          busy: busy,
          onPressed: canGrantAccess
              ? () => run(() async {
                  await store.api.patch('/admin/users/$userId', {
                    'privileged': privileged,
                    'admin_permissions': perms,
                  });
                }, doneNotice: tr('Access saved.'))
              : null,
        ),
        if (isPrivilegedActor) ...[
          const SizedBox(height: 16),
          const AdminEyebrow('Admin roles'),
          const SizedBox(height: 8),
          AdminUserRolesEditor(userId: userId),
        ],
      ],
    );
  }

  // -- Log in as user ---------------------------------------------------------

  Widget _loginTab(ClientStore store) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Generate a session and continue to DawnChat as the selected user.'),
          style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 13),
        ),
        const SizedBox(height: 8),
        Text(
          tr('A banner lets you return to your own account; returning revokes '
              'the impersonated session. The action is audit-logged.'),
          style: TextStyle(color: context.cs.onSurfaceVariant, fontSize: 12),
        ),
        const SizedBox(height: 14),
        AdminActionButton(
          label: tr('Generate session'),
          kind: AdminActionKind.indigo,
          busy: busy,
          onPressed: () async {
            final confirmed = await confirmYesNo(
              context,
              title: tr('Impersonate {user}?', {
                'user': '@${widget.user['username']}',
              }),
              body: tr('You will be signed in as this user and can act as them.'),
              confirmLabel: 'Impersonate',
              destructive: true,
            );
            if (!confirmed || !mounted) return;
            await run(() async {
              final r = await store.api
                      .post('/admin/users/$userId/impersonate', const {})
                  as Map;
              final token = r['session_token'] as String?;
              final uid = r['user_id'] as String?;
              if (token == null || uid == null) {
                throw StateError('missing session token');
              }
              await store.impersonate(uid, token);
              if (!mounted) return;
              Navigator.of(context).pop();
              context.goPath('/');
            });
          },
        ),
      ],
    );
  }

  // -- Platform ban -----------------------------------------------------------

  Widget _banTab(ClientStore store) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminEyebrow('Platform ban & account disablement'),
        const SizedBox(height: 10),
        if (banned)
          AdminTag.danger('BANNED')
        else
          AdminTag.good('ACTIVE'),
        const SizedBox(height: 14),
        if (banned)
          AdminActionButton(
            label: tr('Unban user & restore account'),
            kind: AdminActionKind.success,
            busy: busy,
            onPressed: () => run(() async {
              await store.api.delete('/admin/users/$userId/ban');
              banned = false;
              disabled = false;
            }, doneNotice: tr('Ban revoked.')),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: banReason,
                decoration: adminInputDecoration(
                  tr('Reason for platform ban'),
                  hint: tr('Terms of Service violation'),
                ),
              ),
              const SizedBox(height: 12),
              AdminActionButton(
                label: tr('Issue platform ban'),
                kind: AdminActionKind.danger,
                busy: busy,
                onPressed: () async {
                  final confirmed = await confirmYesNo(
                    context,
                    title: tr('Ban {user}?', {
                      'user': '@${widget.user['username']}',
                    }),
                    body: tr('Issue a platform-wide ban and revoke this '
                        "user's sessions?"),
                    confirmLabel: 'Ban',
                    destructive: true,
                  );
                  if (!confirmed || !mounted) return;
                  await run(() async {
                    await store.api.post('/admin/users/$userId/ban', {
                      'reason': banReason.text.trim(),
                    });
                    banned = true;
                    disabled = true;
                  }, doneNotice: tr('User banned.'));
                },
              ),
            ],
          ),
      ],
    );
  }
}

/// Moderation standing panel — strikes, bans and suspend controls — embedded
/// in the user dialog's Safety strikes tab.
class UserStanding extends StatefulWidget {
  const UserStanding({super.key, required this.userId});
  final String userId;

  @override
  State<UserStanding> createState() => _UserStandingState();
}

class _UserStandingState extends State<UserStanding> {
  Map<String, dynamic>? _standing;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<ClientStore>().api.get(
            '/admin/users/${widget.userId}/standing',
          ) as Map;
      if (mounted) {
        setState(() {
          _standing = r.cast<String, dynamic>();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _restrict(String action) async {
    int? durationSecs;
    String reason = '';
    if (action == 'suspend') {
      final dur = await promptText(
        context,
        tr('Suspend account'),
        label: tr('Duration in hours (empty = indefinite)'),
      );
      if (dur == null || !mounted) return;
      final h = int.tryParse(dur.trim());
      if (dur.trim().isNotEmpty && (h == null || h <= 0)) {
        showSnack(context, tr('Invalid duration.'));
        return;
      }
      durationSecs = h == null ? null : h * 3600;
      final r = await promptText(context, tr('Reason'), label: tr('Reason'));
      if (r == null || !mounted) return;
      reason = r.trim();
    }
    try {
      await context.read<ClientStore>().api.post(
        '/admin/users/${widget.userId}/restrict',
        {
          'action': action,
          'duration_secs': ?durationSecs,
          'reason': reason,
        },
      );
      _load();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final s = _standing;
    if (_error != null) {
      return Text(_error!, style: TextStyle(color: cs.error, fontSize: 12));
    }
    if (s == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(),
      );
    }
    final bans = (s['bans'] as List?) ?? const [];
    final banned = s['banned'] == true;
    final disabled = s['disabled'] == true;
    final suspendedUntil = s['suspended_until'] as String?;
    final strikes = (s['strike_count'] as num?)?.toInt() ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AdminEyebrow('Safety strikes & disciplinary record'),
        const SizedBox(height: 10),
        Text(
          'Strikes: $strikes'
          '${disabled ? ' · ${tr('Disabled')}' : ''}'
          '${suspendedUntil != null ? ' · ${tr('Suspended until')} ${suspendedUntil.split('T').first}' : ''}',
          style: const TextStyle(fontSize: 12),
        ),
        if (bans.isNotEmpty) ...[
          const SizedBox(height: 6),
          for (final b in bans.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: AdminPanel(
                padding: const EdgeInsets.all(9),
                child: Text(
                  '${b['active'] == true ? tr('Active ban') : tr('Ban lifted')} — ${b['reason'] ?? ''}'
                  '${b['expires_at'] != null ? ' · ${tr('expires')} ${(b['expires_at'] as String).split('T').first}' : ' · ${tr('permanent')}'}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            if (!banned)
              AdminActionButton(
                label: tr('Suspend'),
                onPressed: () => _restrict('suspend'),
              ),
            if (disabled && !banned)
              AdminActionButton(
                label: tr('Unsuspend'),
                kind: AdminActionKind.success,
                onPressed: () => _restrict('unsuspend'),
              ),
          ],
        ),
      ],
    );
  }
}
