import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../desktop/autostart.dart';

import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../router.dart';
import '../profile/profile.dart' show showAddBot;
import '../../core/image_cache.dart';
import '../../core/languages.dart';
import '../../core/links.dart';
import '../../core/session_name.dart';
import '../../push/push_service.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../voice/voice_keybinds.dart';
import '../../voice/voice_manager.dart';
import '../../voice/voice_utils.dart';
import '../messaging/markdown_view.dart';
import '../messaging/time_utils.dart';
import '../modals/app_dialog.dart';
import '../menus/account_switcher.dart';
import '../widgets.dart';
import '../font_scale.dart';
import 'discoverable.dart';
import 'settings_page.dart' show isDesktopPlatform;
import 'keybinds_page.dart';
import 'permission_editor.dart';
import 'profile_editor.dart';
import '../../core/i18n.dart';

class SettingsBody extends StatelessWidget {
  const SettingsBody({super.key, required this.page, required this.onNavigate});
  final String page;
  final void Function(String) onNavigate;

  @override
  Widget build(BuildContext context) {
    final body = page.startsWith('bots/')
        ? BotView(id: page.substring(5), onBack: () => onNavigate('bots'))
        : switch (page) {
            'account' => const AccountPage(),
            'profile' => ProfilePage(onNavigate: onNavigate),
            'sessions' => const SessionsPage(),
            'bots' => BotsPage(onOpen: (id) => onNavigate('bots/$id')),
            'feedback' => const FeedbackPage(),
            'voice' => const VoicePage(),
            'keybinds' => KeybindsPage(onNavigate: onNavigate),
            'appearance' => const AppearancePage(),
            'accessibility' => const AccessibilityPage(),
            'notifications' => const NotificationsPage(),
            'language' => const LanguagePage(),
            'native' => const NativePage(),
            'advanced' => const AdvancedPage(),
            _ => const SizedBox.shrink(),
          };
    // Owned integration surface for font scaling while `app.dart` (the root
    // MaterialApp builder) is owned by parallel work. See ui/font_scale.dart.
    return FontScale(child: body);
  }
}

Widget _gap([double h = 24]) => SizedBox(height: h);

class _Check extends StatelessWidget {
  const _Check(this.value);
  final bool value;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Checkbox(value: value, onChanged: (_) {}),
  );
}

class _Select<T> extends StatelessWidget {
  const _Select({
    required this.icon,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final T value;
  final Map<T, (String, String?)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return CategoryButton(
      icon: Icon(icon),
      title: Text(tr(title)),
      description: Text(tr(options[value]?.$1 ?? '')),
      action: const Icon(Icons.unfold_more),
      onTap: () async {
        final picked = await showModalBottomSheet<T>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (c) => DraggableScrollableSheet(
            expand: false,
            initialChildSize: .6,
            maxChildSize: .9,
            builder: (c, ctl) => ListView(
              controller: ctl,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final e in options.entries)
                  ListTile(
                    title: Text(tr(e.value.$1)),
                    subtitle: e.value.$2 == null ? null : Text(tr(e.value.$2!)),
                    trailing: e.key == value ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(c, e.key),
                  ),
              ],
            ),
          ),
        );
        if (picked != null) onChanged(picked);
      },
    );
  }
}

// ---------------- Account ----------------

class AccountPage extends StatefulWidget {
  const AccountPage({super.key});
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  String _email = '•••••••••••@•••••••••••';
  Map<String, dynamic>? _mfa;

  @override
  void initState() {
    super.initState();
    _loadMfa();
  }

  Future<void> _loadMfa() async {
    try {
      final r = ((await context.read<ClientStore>().api.get(
        '/auth/mfa',
      )) as Map).cast<String, dynamic>();
      if (mounted) setState(() => _mfa = r);
    } catch (_) {}
  }

  Future<String?> _ticket() async {
    final store = context.read<ClientStore>();
    final pw = await _password(context, 'Confirm your password');
    if (pw == null) return null;
    final r = await store.api.put('/auth/mfa/ticket', {'password': pw}) as Map;
    return r['token'] as String;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final me = store.me;
    final badges = _badgeAssets((me?['badges'] as Map?) ?? const {});
    final stillOwn = store.servers.values.any(
      (s) => s['owner'] == store.userId,
    );

    Future<void> guard(Future<void> Function() fn) async {
      try {
        await fn();
      } catch (e) {
        if (context.mounted) showSnack(context, errorText(e));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: br(Radii.lg),
          ),
          child: Row(
            children: [
              UserAvatar(userId: store.userId, size: 64, showStatus: true),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      store.displayName(store.userId),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${me?['username']}#${me?['discriminator']}',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                    if (badges.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 6,
                          children: [
                            for (final b in badges)
                              SvgPicture.asset(
                                'assets/badges/$b.svg',
                                width: 22,
                                height: 22,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _gap(),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: const Icon(Icons.switch_account_outlined),
              title: Text(tr('Switch account')),
              description: Text(
                tr('Choose between accounts saved on this device'),
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () => showAccountSwitcher(context),
            ),
            CategoryButton(
              icon: const Icon(Icons.group_add_outlined),
              title: Text(tr('Add an account')),
              description: Text(
                tr('Add an additional account login for fast-switching'),
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () => guard(() async {
                Navigator.of(context).pop();
                await store.stowActiveAccount();
              }),
            ),
            CategoryButton(
              icon: const Icon(Icons.alternate_email),
              title: Text(tr('Username')),
              description: Text('${me?['username']}'),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final name = await promptText(
                  context,
                  tr('Change username'),
                  label: 'New username',
                  initial: me?['username'] as String?,
                );
                if (name == null || name.isEmpty || !context.mounted) return;
                final pw = await _password(context, 'Confirm your password');
                if (pw == null) return;
                await guard(
                  () => store.api.patch('/users/@me/username', {
                    'username': name,
                    'password': pw,
                  }),
                );
              },
            ),
            CategoryButton(
              icon: const Icon(Icons.mail_outline),
              title: Text(tr('Email')),
              description: Row(
                children: [
                  Flexible(
                    child: Text(_email, overflow: TextOverflow.ellipsis),
                  ),
                  if (_email.startsWith('•'))
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: InkWell(
                        onTap: () async {
                          final r =
                              await store.api.get('/auth/account') as Map;
                          if (mounted) {
                            setState(() => _email = r['email'] as String);
                          }
                        },
                        child: Text(
                          'Reveal',
                          style: TextStyle(color: cs.primary),
                        ),
                      ),
                    ),
                ],
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final email = await promptText(
                  context,
                  'Change email',
                  label: 'New email',
                );
                if (email == null || email.isEmpty || !context.mounted) return;
                final pw = await _password(context, 'Confirm your password');
                if (pw == null) return;
                await guard(
                  () => store.api.patch('/auth/account/change/email', {
                    'email': email,
                    'current_password': pw,
                  }),
                );
              },
            ),
            CategoryButton(
              icon: const Icon(Icons.password),
              title: Text(tr('Password')),
              description: const Text('•••••••••'),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final newPw = await promptText(
                  context,
                  'Change password',
                  label: tr('New Password'),
                );
                if (newPw == null || newPw.isEmpty || !context.mounted) return;
                final pw = await _password(
                  context,
                  'Confirm your current password',
                );
                if (pw == null) return;
                await guard(
                  () => store.api.patch('/auth/account/change/password', {
                    'password': newPw,
                    'current_password': pw,
                  }),
                );
              },
            ),
          ],
        ),
        _gap(),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: const Icon(Icons.verified_user_outlined),
              title: Text(tr('Recovery Codes')),
              description: Text(
                tr(
                  'Configure a way to get back into your account in case your 2FA is lost',
                ),
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final ticket = await _ticket();
                if (ticket == null) return;
                await guard(() async {
                  final enabled = _mfa?['recovery_active'] == true;
                  final codes = enabled
                      ? await store.api.request(
                          'POST',
                          '/auth/mfa/recovery',
                          headers: {'x-mfa-ticket': ticket},
                        )
                      : await store.api.request(
                          'PATCH',
                          '/auth/mfa/recovery',
                          headers: {'x-mfa-ticket': ticket},
                        );
                  if (!context.mounted) return;
                  final list = (codes as List).cast<String>();
                  await showAppDialog<void>(
                    context,
                    title: tr('Your recovery codes'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          tr('Please save these to a safe location.'),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: Gap.md),
                        SelectableText(
                          list.join('\n'),
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 14,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                    actions: [
                      DlgAction(
                        tr('Reset'),
                        onPressed: () async {
                          // Regenerate: re-run the same MFA-ticket flow.
                          final t2 = await _ticket();
                          if (t2 == null) return false;
                          final fresh = await store.api.request(
                            'POST',
                            '/auth/mfa/recovery',
                            headers: {'x-mfa-ticket': t2},
                          );
                          if (!context.mounted) return false;
                          await showAppDialog<void>(
                            context,
                            title: tr('Your recovery codes'),
                            content: SelectableText(
                              (fresh as List).join('\n'),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 14,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          );
                          _loadMfa();
                          return null;
                        },
                      ),
                      DlgAction(tr('Done')),
                    ],
                  );
                  _loadMfa();
                });
              },
            ),
            CategoryButton(
              icon: const Icon(Icons.lock_outline),
              title: Text(tr('Authenticator App')),
              description: Text(
                _mfa?['authenticator_enabled'] == true
                    ? 'Remove one-time password authenticator'
                    : 'Configure one-time password authentication',
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final ticket = await _ticket();
                if (ticket == null) return;
                await guard(() async {
                  final hdr = {'x-mfa-ticket': ticket};
                  if (_mfa?['authenticator_enabled'] == true) {
                    await store.api.request(
                      'DELETE',
                      '/auth/mfa/totp',
                      headers: hdr,
                    );
                  } else {
                    final secret =
                        ((await store.api.request(
                              'POST',
                              '/auth/mfa/totp',
                              headers: hdr,
                            )) as Map)['secret']
                            as String;
                    if (!context.mounted) return;
                    final code = await promptText(
                      context,
                      'Enable authenticator',
                      label:
                          'Add this secret to your app: $secret — then enter the code',
                      action: 'Enable',
                    );
                    if (code == null || code.isEmpty) return;
                    await store.api.put('/auth/mfa/totp', {'totp_code': code});
                  }
                  _loadMfa();
                });
              },
            ),
          ],
        ),
        _gap(),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: Icon(Icons.block, color: cs.error),
              title: Text(tr('Disable Account')),
              description: Text(
                tr(
                  "You won't be able to access your account unless you contact support - however, your data will not be deleted.",
                ),
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final ticket = await _ticket();
                if (ticket == null) return;
                await guard(() async {
                  await store.api.request(
                    'POST',
                    '/auth/account/disable',
                    headers: {'x-mfa-ticket': ticket},
                  );
                  await store.logout();
                });
              },
            ),
            CategoryButton(
              icon: Icon(Icons.delete_outline, color: cs.error),
              title: Text(
                stillOwn
                    ? 'Cannot delete account until servers are deleted or transferred'
                    : 'Delete Account',
              ),
              description: Text(
                tr(
                  'Your account and all of your data (including your messages and friends list) will be queued for deletion. A confirmation email will be sent - you can cancel this within 7 days by contacting support.',
                ),
              ),
              action: stillOwn ? null : const Icon(Icons.chevron_right),
              onTap: stillOwn
                  ? null
                  : () async {
                      final ticket = await _ticket();
                      if (ticket == null) return;
                      await guard(() async {
                        await store.api.request(
                          'POST',
                          '/auth/account/delete',
                          headers: {'x-mfa-ticket': ticket},
                        );
                        await store.logout();
                      });
                    },
            ),
          ],
        ),
      ],
    );
  }
}

Future<String?> _password(BuildContext context, String title) async {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr(title)),
      content: TextField(
        controller: ctl,
        obscureText: true,
        autofocus: true,
        decoration: InputDecoration(labelText: tr('Password')),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, ctl.text),
          child: Text(tr('Confirm')),
        ),
      ],
    ),
  );
}

List<String> _badgeAssets(Map<dynamic, dynamic> badges) {
  const map = {
    'com.dawnchat.badges.Developer': 'developer',
    'com.dawnchat.badges.Translator': 'translator',
    'com.dawnchat.badges.Supporter': 'supporter',
    'com.dawnchat.badges.ResponsibleDisclosure': 'verified',
    'com.dawnchat.badges.Founder': 'founder',
    'com.dawnchat.badges.PlatformModeration': 'moderation',
    'com.dawnchat.badges.ActiveSupporter': 'supporter',
    'com.dawnchat.badges.Paw': 'paw',
    'com.dawnchat.badges.EarlyAdopter': 'early_adopter',
    'com.dawnchat.badges.ReservedRelevantJokeBadge1': 'amog',
    'com.dawnchat.badges.ReservedRelevantJokeBadge2': 'amorbus',
  };
  return [
    for (final e in map.entries)
      if (badges[e.key] == true) e.value,
  ];
}

// ---------------- Sessions ----------------

class SessionsPage extends StatefulWidget {
  const SessionsPage({super.key});
  @override
  State<SessionsPage> createState() => _SessionsPageState();
}

class _SessionsPageState extends State<SessionsPage> {
  List<Map<String, dynamic>>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await context.read<ClientStore>().sessions();
    if (mounted) setState(() => _list = s);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<ClientStore>();
    final cs = context.cs;
    final list = _list;
    if (list == null) return const Center(child: CircularProgressIndicator());
    final current = context.read<SettingsStore>().sessionIdFor(store.host);
    Future<String?> mfaTicket() async {
      final store = context.read<ClientStore>();
      final pw = await _password(context, 'Confirm your password');
      if (pw == null) return null;
      final r =
          await store.api.put('/auth/mfa/ticket', {'password': pw}) as Map;
      return r['token'] as String;
    }

    Future<void> signOutAll() async {
      final ticket = await mfaTicket();
      if (ticket == null || !mounted) return;
      await store.api.request(
        'DELETE',
        '/auth/session/all',
        headers: {'x-mfa-ticket': ticket},
      );
      _load();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.tonal(
          onPressed: () async {
            if (await confirm(
              context,
              'Are you sure you want to clear your sessions?',
              'You cannot undo this action.',
              action: tr('Accept'),
            )) {
              try {
                await signOutAll();
              } catch (e) {
                if (context.mounted) showSnack(context, errorText(e));
              }
            }
          },
          child: Text(tr('Log out of all other sessions')),
        ),
        _gap(16),
        CategoryGroup(
          children: [
            for (final s in list)
              CategoryButton(
                icon: Icon(sessionIconForName(s['name'] as String?)),
                title: Text(
                  '${s['name'] ?? 'Unknown'}${s['_id'] == current ? ' (this device)' : ''}',
                ),
                description: Text(s['_id'] as String),
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      tooltip: tr('Rename session'),
                      onPressed: () async {
                        final name = await promptText(
                          context,
                          tr('Rename Session'),
                          label: tr('Name'),
                          initial: s['name'] as String?,
                        );
                        if (name == null || name.isEmpty || !mounted) return;
                        try {
                          await store.api.patch('/auth/session/${s['_id']}', {
                            'friendly_name': name,
                          });
                          _load();
                        } catch (e) {
                          if (context.mounted) showSnack(context, errorText(e));
                        }
                      },
                    ),
                    if (s['_id'] != current)
                      IconButton(
                        icon: Icon(Icons.logout, color: cs.error),
                        tooltip: tr('Revoke session'),
                        onPressed: () async {
                          // Individual revocation requires a validated MFA
                          // ticket, exactly like revoke-all (matches the
                          // canonical Rust backend behaviour).
                          try {
                            final ticket = await mfaTicket();
                            if (ticket == null || !mounted) return;
                            await store.revokeSession(
                              s['_id'] as String,
                              mfaTicket: ticket,
                            );
                            _load();
                          } catch (e) {
                            if (context.mounted) showSnack(context, errorText(e));
                          }
                        },
                      ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

// ---------------- Bots ----------------

class BotsPage extends StatefulWidget {
  const BotsPage({super.key, required this.onOpen});
  final void Function(String) onOpen;
  @override
  State<BotsPage> createState() => _BotsPageState();
}

class _BotsPageState extends State<BotsPage> {
  List<Map<String, dynamic>>? _bots;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final b = await context.read<ClientStore>().myBots();
    if (mounted) setState(() => _bots = b);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final bots = _bots;
    if (bots == null) return const Center(child: CircularProgressIndicator());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.icon(
          icon: const Icon(Icons.add),
          label: Text(tr('Create Bot')),
          onPressed: () async {
            final name = await promptText(
              context,
              tr('Create Bot'),
              label: 'Bot name',
              action: tr('Create'),
            );
            if (name == null || name.isEmpty) return;
            try {
              await store.api.post('/bots/create', {'name': name});
              _load();
            } catch (e) {
              if (context.mounted) showSnack(context, errorText(e));
            }
          },
        ),
        _gap(16),
        if (bots.isEmpty)
          const Text("You haven't created any bots yet.")
        else
          CategoryGroup(
            children: [
              for (final b in bots)
                CategoryButton(
                  icon: UserAvatar(userId: b['_id'] as String?, size: 28),
                  title: Text(store.displayName(b['_id'] as String?)),
                  action: const Icon(Icons.chevron_right),
                  onTap: () => widget.onOpen(b['_id'] as String),
                ),
            ],
          ),
      ],
    );
  }
}

class BotView extends StatefulWidget {
  const BotView({super.key, required this.id, required this.onBack});
  final String id;
  final VoidCallback onBack;
  @override
  State<BotView> createState() => _BotViewState();
}

class _BotViewState extends State<BotView> {
  String? _token;
  bool _public = false;
  bool _discoverable = false;
  bool _loading = true;
  bool _editingPermissions = false;
  PermissionValue _defaultPermissions = const PermissionValue({});
  String? _error;

  Future<void> _load() async {
    final store = context.read<ClientStore>();
    try {
      final response = await store.api.get('/bots/${widget.id}') as Map;
      final bot = (response['bot'] as Map?) ?? response;
      if (response['user'] is Map) {
        store.users[widget.id] = (response['user'] as Map)
            .cast<String, dynamic>();
      } else {
        await store.fetchUser(widget.id);
      }
      if (mounted) {
        setState(() {
          _token = bot['token'] as String?;
          _public = bot['public'] == true;
          _discoverable = bot['discoverable'] == true;
          _defaultPermissions = PermissionValue.from(
            bot['default_permissions'],
          );
          _loading = false;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = errorText(error);
        });
      }
    }
  }

  Future<void> _update(Map<String, dynamic> body) async {
    try {
      await context.read<ClientStore>().api.patch('/bots/${widget.id}', body);
      await _load();
    } catch (error) {
      if (mounted) showSnack(context, errorText(error));
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.read<ClientStore>();
    final cs = context.cs;
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Column(
        children: [
          Text(_error!),
          TextButton(onPressed: _load, child: Text(tr('Try again'))),
        ],
      );
    }
    if (_editingPermissions) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: () => setState(() => _editingPermissions = false),
            icon: const Icon(Icons.arrow_back),
            label: Text(tr('Bot settings')),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Permissions'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  tr('Permissions this bot is added to servers with'),
                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          PermissionSettings(
            key: ValueKey('bot-permissions-${widget.id}'),
            initial: _defaultPermissions.cached,
            overrides: false,
            server: true,
            // Valid here: bot default permissions are copied into a managed
            // role at invite time, and roles may carry Administrator.
            showAdministrator: true,
            onSave: (value) async {
              final response = await store.api.patch('/bots/${widget.id}', {
                'default_permissions': value.payload,
              });
              Object? updated = value.cached;
              if (response is Map) {
                final bot = (response['bot'] as Map?) ?? response;
                updated = bot['default_permissions'] ?? value.cached;
              }
              if (mounted) {
                setState(
                  () => _defaultPermissions = PermissionValue.from(updated),
                );
              }
            },
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProfilePage(
          key: ValueKey(widget.id),
          userId: widget.id,
          onNavigate: (_) {},
        ),
        _gap(24),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: const Icon(Icons.badge_outlined),
              title: Text(tr('Change Username')),
              action: const Icon(Icons.chevron_right),
              onTap: () async {
                final name = await promptText(
                  context,
                  tr('Change bot username'),
                  label: tr('Username'),
                  initial: store.user(widget.id)?['username'] as String?,
                );
                if (name != null && name.trim().isNotEmpty) {
                  await _update({'name': name.trim()});
                }
              },
            ),
            CategoryButton(
              icon: const Icon(Icons.restart_alt),
              title: Text(tr('Reset Token')),
              description: Text(
                tr('Generate a new token if it gets lost or compromised'),
              ),
              onTap: () async {
                if (await confirm(
                  context,
                  tr('Reset Token'),
                  tr(
                    'This will invalidate the current token and stop any existing instances of the bot from running.',
                  ),
                  action: tr('Reset'),
                )) {
                  await _update({
                    'remove': ['Token'],
                  });
                }
              },
            ),
            CategoryButton(
              icon: const Icon(Icons.admin_panel_settings_outlined),
              title: Text(tr('Permissions')),
              description: Text(
                tr('Permissions this bot is added to servers with'),
              ),
              action: const Icon(Icons.chevron_right),
              onTap: () => setState(() => _editingPermissions = true),
            ),
            CategoryButton(
              icon: const Icon(Icons.person_add_outlined),
              title: Text(tr('Invite Bot')),
              onTap: () async {
                try {
                  final invite =
                      await store.api.get('/bots/${widget.id}/invite') as Map;
                  if (context.mounted) {
                    await showAddBot(context, invite.cast<String, dynamic>());
                  }
                } catch (error) {
                  if (context.mounted) showSnack(context, errorText(error));
                }
              },
            ),
            CategoryButton(
              icon: const Icon(Icons.link),
              title: Text(tr('Copy Invite URL')),
              onTap: () =>
                  copyText(context, context.fullHref('/bot/${widget.id}')),
            ),
            CategoryButton(
              icon: const Icon(Icons.copy),
              title: Text(tr('Copy ID')),
              onTap: () => copyText(context, widget.id),
            ),
            CategoryButton(
              icon: const Icon(Icons.key),
              title: const Text('Token'),
              description: Text(_token == null ? 'Loading…' : '•' * 24),
              action: IconButton(
                icon: const Icon(Icons.copy),
                onPressed: _token == null
                    ? null
                    : () => copyText(context, _token!),
              ),
            ),
            CategoryButton(
              icon: const Icon(Icons.public),
              title: const Text('Public bot'),
              description: const Text(
                'Allow anyone to add this bot to their servers.',
              ),
              action: Switch(
                value: _public,
                onChanged: (v) => _update({'public': v}),
              ),
            ),
            CategoryButton(
              icon: Icon(Icons.delete_outline, color: cs.error),
              title: Text(tr('Delete Bot')),
              destructive: true,
              onTap: () async {
                if (await confirm(
                  context,
                  'Delete bot?',
                  'This cannot be undone.',
                  action: tr('Delete'),
                )) {
                  await store.api.delete('/bots/${widget.id}');
                  widget.onBack();
                }
              },
            ),
          ],
        ),
        _gap(24),
        Text(
          tr('Discover'),
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
        ),
        _gap(8),
        if (!_public)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              tr('Only public bots can be listed in Discover.'),
              style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
            ),
          ),
        DiscoverableStatus(
          id: widget.id,
          kind: 'bot',
          listed: _discoverable,
        ),
      ],
    );
  }
}

// ---------------- Feedback ----------------

class FeedbackPage extends StatelessWidget {
  const FeedbackPage({super.key});
  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final inLounge = store.servers.containsKey(loungeServerId);
    Widget link(IconData i, String t, String d, String url) => CategoryButton(
      icon: Icon(i),
      title: Text(tr(t)),
      description: Text(tr(d)),
      action: const Icon(Icons.open_in_new),
      onTap: () => openUrl(url),
    );
    return CategoryGroup(
      children: [
        link(
          Icons.star_outline,
          tr('Submit feature suggestion'),
          tr('Suggest new DawnChat features on GitHub discussions.'),
          roadmapUrl,
        ),
        link(
          Icons.format_list_numbered,
          tr('Feedback'),
          tr('Submit feedback'),
          feedbackUrl,
        ),
        link(
          Icons.bug_report_outlined,
          tr('Bug Tracker'),
          tr('View currently active bug reports here.'),
          bugTrackerUrl,
        ),
        CategoryButton(
          icon: const Icon(Icons.groups_3),
          title: Text(
            inLounge ? 'Go to the DawnChat Lounge' : 'Join the DawnChat Lounge',
          ),
          description: Text(
            tr(
              'You can report issues and discuss improvements with us directly here.',
            ),
          ),
          onTap: () {
            Navigator.of(context).pop();
            final host = store.host;
            final path = inLounge
                ? '/server/$loungeServerId'
                : '/invite/Testers';
            GoRouterNav.go(context, host == null ? path : '/i/$host$path');
          },
        ),
      ],
    );
  }
}

class GoRouterNav {
  static void go(BuildContext context, String path) => context.go(path);
}

// ---------------- Voice ----------------

class VoicePage extends StatefulWidget {
  const VoicePage({super.key});
  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  List<lk.MediaDevice> _devices = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await lk.Hardware.instance.enumerateDevices();
      if (mounted) setState(() => _devices = d);
    } catch (_) {}
  }

  Map<String?, (String, String?)> _opts(String kind, String fallback) {
    final out = <String?, (String, String?)>{null: ('Default', null)};
    var n = 0;
    for (final d in _devices.where((d) => d.kind == kind)) {
      if (d.deviceId == 'default') continue;
      n++;
      out[d.deviceId] = (
        d.label.trim().isEmpty ? '$fallback $n' : d.label,
        null,
      );
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final keybinds = context.read<VoiceManager>().keybinds;
    final video = context.read<ClientStore>().api.config?.video ?? true;
    String pct(double v) => '${(v * 100).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CategoryGroup(
          children: [
            _Select<String?>(
              icon: Icons.mic,
              title: tr('Select audio input'),
              value: s.audioInput,
              options: _opts('audioinput', 'Microphone'),
              onChanged: (v) => s.audioInput = v,
            ),
            _Select<String?>(
              icon: Icons.speaker,
              title: tr('Select audio output'),
              value: s.audioOutput,
              options: _opts('audiooutput', 'Speaker'),
              onChanged: (v) => s.audioOutput = v,
            ),
            if (video)
              _Select<String?>(
                icon: Icons.videocam_outlined,
                title: tr('Select video input'),
                value: s.videoInput,
                options: _opts('videoinput', 'Camera'),
                onChanged: (v) => s.videoInput = v,
              ),
          ],
        ),
        if (voiceKeybindsSupported) ...[
          SectionTitle(tr('Input Mode')),
          CategoryGroup(
            children: [
              _Select<String>(
                icon: Icons.settings_voice,
                title: tr('Select input mode'),
                value: s.inputMode,
                options: const {
                  'voice_activity': ('Voice Activity', null),
                  'push_to_talk': (
                    'Push to Talk',
                    'Only send audio while you hold a key down',
                  ),
                },
                onChanged: (v) => s.inputMode = v,
              ),
              VoiceKeybindSettingTile(
                action: s.inputMode == 'push_to_talk'
                    ? VoiceKeybindAction.pushToTalk
                    : VoiceKeybindAction.pushToMute,
                controller: keybinds,
              ),
              VoiceKeybindSettingTile(
                action: VoiceKeybindAction.toggleMute,
                controller: keybinds,
              ),
              VoiceKeybindSettingTile(
                action: VoiceKeybindAction.toggleDeafen,
                controller: keybinds,
              ),
            ],
          ),
          if (s.inputMode == 'push_to_talk') ...[
            Text(
              'Push to Talk Release Delay  ${s.pushToTalkReleaseDelay}ms',
              style: context.tt.labelLarge,
            ),
            Slider(
              value: s.pushToTalkReleaseDelay.toDouble(),
              min: 0,
              max: 1000,
              divisions: 50,
              onChanged: (v) => s.pushToTalkReleaseDelay = v.round(),
            ),
          ],
        ],
        if (doubleClickJoinAvailable) ...[
          SectionTitle(tr('Voice Channels')),
          CategoryGroup(
            children: [
              CategoryButton(
                icon: const Icon(Icons.headset_mic_outlined),
                title: Text(tr('Join voice channels with a double click')),
                description: Text(
                  tr(
                    'Double-click a voice channel in the channel list to join it straight away.',
                  ),
                ),
                action: _Check(s.joinOnDoubleClick),
                onTap: () => s.joinOnDoubleClick = !s.joinOnDoubleClick,
              ),
            ],
          ),
        ],
        _gap(16),
        Text(
          'Input Volume  ${pct(s.inputVolume)}',
          style: context.tt.labelLarge,
        ),
        Slider(
          value: s.inputVolume,
          min: 0,
          max: 3,
          divisions: 30,
          onChanged: (v) => s.inputVolume = v,
        ),
        Text(
          'Output Volume  ${pct(s.outputVolume)}',
          style: context.tt.labelLarge,
        ),
        Slider(
          value: s.outputVolume,
          min: 0,
          max: 3,
          divisions: 30,
          onChanged: (v) => s.outputVolume = v,
        ),
        SectionTitle(tr('Voice Processing')),
        CategoryGroup(
          children: [
            _Select<String>(
              icon: Icons.graphic_eq,
              title: tr('Select noise suppression'),
              value: s.noiseSuppression,
              options: const {
                'disabled': ('Disabled', null),
                'browser': ('Browser', null),
                'enhanced': ('Enhanced (RNNoise)', 'Powered by RNNoise'),
              },
              onChanged: (v) => s.noiseSuppression = v,
            ),
            CategoryButton(
              title: Text(tr('Browser Echo Cancellation')),
              action: _Check(s.echoCancellation),
              onTap: () => s.echoCancellation = !s.echoCancellation,
            ),
            CategoryButton(
              title: Text(tr('Automatic Gain Control')),
              action: _Check(s.autoGainControl),
              onTap: () => s.autoGainControl = !s.autoGainControl,
            ),
          ],
        ),
        SectionTitle(tr('Screen Share Settings')),
        CategoryGroup(
          children: [
            _Select<String>(
              icon: Icons.screen_share,
              title: tr('Select screen share quality'),
              value: s.screenShareQuality,
              options: const {
                'low': ('720p at 30fps', null),
                'high': ('1080p at 30fps', null),
                'text': ('Source resolution at 5fps (best for text)', null),
              },
              onChanged: (v) => s.screenShareQuality = v,
            ),
            CategoryButton(
              title: Text(tr('Always Ask for Screen Share Quality')),
              action: _Check(s.screenShareQualityAsk),
              onTap: () => s.screenShareQualityAsk = !s.screenShareQualityAsk,
            ),
            CategoryButton(
              title: const Text('Share Audio with Screen Share'),
              action: _Check(s.screenShareAudio),
              onTap: () => s.screenShareAudio = !s.screenShareAudio,
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------- Appearance ----------------

class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final store = context.watch<ClientStore>();
    final cs = context.cs;

    Widget connected<T>(
      List<(String, T)> items,
      T value,
      ValueChanged<T> onSel, {
      bool small = false,
    }) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SegmentedButton<T>(
        showSelectedIcon: false,
        style: small
            ? const ButtonStyle(
                visualDensity: VisualDensity.compact,
                textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12)),
              )
            : null,
        segments: [
          for (final i in items)
            ButtonSegment(value: i.$2, label: Text(tr(i.$1))),
        ],
        selected: {value},
        onSelectionChanged: (v) => onSel(v.first),
      ),
    );

    const accents = [
      '#FF5733',
      '#ffdc2f',
      '#9bf088',
      '#54ecc1',
      '#549bec',
      '#5470ec',
      '#8C5FD3',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.md),
          child: Text(
            tr(
              'Material You colours are generated from your accent colour. Advanced users can override individual semantic colours below.',
            ),
          ),
        ),
        const SectionTitle('Colours', small: true),
        SizedBox(
          width: double.infinity,
          child: connected<String>(
            const [('Light', 'light'), ('Dark', 'dark'), ('System', 'system')],
            s.mode,
            (v) => s.mode = v,
          ),
        ),
        _gap(12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton.filled(
              icon: const Icon(Icons.palette_outlined),
              onPressed: () async {
                final hex = await promptText(
                  context,
                  'Custom accent',
                  label: 'Hex colour (#RRGGBB)',
                  initial: s.m3Accent,
                );
                if (hex != null && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) {
                  s.m3Accent = hex;
                }
              },
            ),
            for (final c in accents)
              InkWell(
                borderRadius: br(24),
                onTap: () => s.m3Accent = c,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: parseHex(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: s.m3Accent.toLowerCase() == c.toLowerCase()
                          ? cs.onSurface
                          : Colors.transparent,
                      width: 3,
                    ),
                  ),
                ),
              ),
          ],
        ),
        _gap(12),
        SizedBox(
          width: double.infinity,
          child: connected<double>(
            const [
              ('Reduced', -1.0),
              ('Normal', 0.0),
              ('More Contrast', 0.5),
              ('High Contrast', 1.0),
            ],
            s.m3Contrast,
            (v) => s.m3Contrast = v,
            small: true,
          ),
        ),
        _gap(8),
        SizedBox(
          width: double.infinity,
          child: connected<String>(
            const [
              ('Monochrome', 'monochrome'),
              ('Neutral', 'neutral'),
              ('Tonal Spot', 'tonal_spot'),
              ('Fruit Salad', 'fruit_salad'),
            ],
            m3Variants.contains(s.m3Variant) &&
                    const {
                      'monochrome',
                      'neutral',
                      'tonal_spot',
                      'fruit_salad',
                    }.contains(s.m3Variant)
                ? s.m3Variant
                : 'tonal_spot',
            (v) => s.m3Variant = v,
            small: true,
          ),
        ),
        _ThemeOverrideEditor(settings: s),
        SectionTitle(tr('Display & Text'), small: true),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: s.blur,
          onChanged: (v) => s.blur = v ?? true,
          title: Text(
            tr(
              'Enable transparency glass/blur effects (slow on older machines)',
            ),
          ),
        ),
        Container(
          constraints: const BoxConstraints(minHeight: 126),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: cs.surfaceContainerLowest,
            borderRadius: br(Radii.lg),
          ),
          padding: const EdgeInsets.all(Gap.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  UserAvatar(userId: store.userId, size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          store.displayName(store.userId),
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: s.messageSize,
                          ),
                        ),
                        Text(
                          'Sphinx of black quartz, judge my vow',
                          style: TextStyle(fontSize: s.messageSize),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: s.messageGroupSpacing),
              Row(
                children: [
                  const UserAvatar(userId: null, size: 36, fallbackName: 'M'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MysticPixie',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: s.messageSize,
                          ),
                        ),
                        Text(
                          'The quick brown fox jumped over the lazy dog',
                          style: monoStyle(
                            s,
                            TextStyle(fontSize: s.messageSize),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        _gap(8),
        Text(tr('Message Size'), style: context.tt.labelLarge),
        Slider(
          value: s.messageSize,
          min: 12,
          max: 24,
          divisions: 12,
          label: '${s.messageSize.round()}',
          onChanged: (v) => s.messageSize = v,
        ),
        Text(tr('Message Group Spacing'), style: context.tt.labelLarge),
        Slider(
          value: s.messageGroupSpacing,
          min: 0,
          max: 16,
          divisions: 16,
          label: '${s.messageGroupSpacing.round()}',
          onChanged: (v) => s.messageGroupSpacing = v,
        ),
        _gap(8),
        Text(tr('Profile Picture shape'), style: context.tt.labelLarge),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            emptySelectionAllowed: true,
            segments: [
              ButtonSegment(value: 0, label: Text(tr('Sharp'))),
              ButtonSegment(value: 15, label: Text(tr('Rounded'))),
              ButtonSegment(value: 50, label: Text(tr('Circular'))),
            ],
            selected: const {0, 15, 50}.contains(s.avatarRadius.round())
                ? {s.avatarRadius.round()}
                : {},
            onSelectionChanged: (v) => s.avatarRadius = v.first.toDouble(),
          ),
        ),
        Slider(
          value: s.avatarRadius,
          min: 0,
          max: 50,
          divisions: 50,
          label: '${s.avatarRadius.round()}',
          onChanged: (v) => s.avatarRadius = v,
        ),
        _gap(8),
        LayoutBuilder(
          builder: (context, box) => DropdownMenu<String>(
            width: math.min(320.0, box.maxWidth),
            label: Text(tr('Interface Font')),
            initialSelection: s.interfaceFont,
            dropdownMenuEntries: [
              for (final f in interfaceFonts)
                DropdownMenuEntry(value: f, label: f),
            ],
            onSelected: (v) => v == null ? null : s.interfaceFont = v,
          ),
        ),
        _gap(16),
        LayoutBuilder(
          builder: (context, box) => DropdownMenu<String>(
            width: math.min(320.0, box.maxWidth),
            label: Text(tr('Monospace Font')),
            initialSelection: s.monospaceFont,
            dropdownMenuEntries: [
              for (final f in monospaceFonts)
                DropdownMenuEntry(value: f, label: f),
            ],
            onSelected: (v) => v == null ? null : s.monospaceFont = v,
          ),
        ),
        SectionTitle(tr('Chat Input'), small: true),
        _gap(8),
        LayoutBuilder(
          builder: (context, box) => DropdownMenu<String>(
            width: math.min(320.0, box.maxWidth),
            label: Text(tr('Emoji Pack (affects your messages only)')),
            initialSelection: s.unicodeEmoji,
            dropdownMenuEntries: [
              for (final p in unicodeEmojiPacks)
                DropdownMenuEntry(
                  value: p,
                  label:
                      const {
                        'fluent-3d': 'Fluent 3D',
                        'fluent-color': 'Fluent Color',
                        'fluent-flat': 'Fluent Flat',
                        'mutant': 'Mutant Remix',
                        'noto': 'Noto',
                        'twemoji': 'Twemoji',
                      }[p] ??
                      p,
                ),
            ],
            onSelected: (v) => v == null ? null : s.unicodeEmoji = v,
          ),
        ),
      ],
    );
  }
}

class _ThemeOverrideEditor extends StatelessWidget {
  const _ThemeOverrideEditor({required this.settings});

  final SettingsStore settings;

  static final _hexRe = RegExp(r'^[0-9a-fA-F]{6}$');

  static String? _normaliseHex(String input) {
    var hex = input.trim();
    if (hex.startsWith('#')) hex = hex.substring(1);
    if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
    if (!_hexRe.hasMatch(hex)) return null;
    return '#${hex.toUpperCase()}';
  }

  Future<void> _editRole(
    BuildContext context,
    String role,
    String label,
  ) async {
    final key = themeOverrideKey(role);
    final input = await promptText(
      context,
      'Custom colour',
      label: 'Hex colour (#RRGGBB, empty to reset)',
      initial: settings.raw<String>(key) ?? '',
    );
    if (input == null || !context.mounted) return;
    if (input.trim().isEmpty) {
      settings.setRaw(key, null);
      return;
    }
    final normalised = _normaliseHex(input);
    if (normalised == null) {
      showSnack(context, 'Enter a hex colour like #RRGGBB');
      return;
    }
    settings.setRaw(key, normalised);
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final keys = [
      for (final role in themeColorOverrideRoles.keys) themeOverrideKey(role),
    ];
    final hasOverrides = keys.any((key) => settings.raw<String>(key) != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(tr('Custom colour overrides'), small: true),
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.sm),
          child: Text(
            tr(
              'These scoped overrides replace individual generated Material colours. They are safer than arbitrary CSS: layout and component behaviour stay native to Flutter.',
            ),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
        for (final entry in themeColorOverrideRoles.entries)
          Builder(
            builder: (context) {
              final key = themeOverrideKey(entry.key);
              final raw = settings.raw<String>(key);
              final override = themeOverrideColor(settings, entry.key);
              final effective = override ?? colorSchemeRole(cs, entry.key);
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: effective,
                    borderRadius: br(Radii.md),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                ),
                title: Text(tr(entry.value)),
                subtitle: Text(
                  raw == null
                      ? tr('Generated from accent')
                      : override == null
                      ? tr('Invalid override')
                      : raw.toUpperCase(),
                ),
                trailing: raw == null
                    ? null
                    : IconButton(
                        tooltip: tr('Reset colour'),
                        icon: const Icon(Icons.restart_alt),
                        onPressed: () => settings.setRaw(key, null),
                      ),
                onTap: () => _editRole(context, entry.key, entry.value),
              );
            },
          ),
        if (hasOverrides)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.clear_all),
              label: Text(tr('Reset all custom colours')),
              onPressed: () {
                for (final key in keys) {
                  settings.setRaw(key, null);
                }
              },
            ),
          ),
        _gap(12),
      ],
    );
  }
}

// ---------------- Accessibility ----------------

class AccessibilityPage extends StatelessWidget {
  const AccessibilityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();

    Widget toggle(
      String title,
      String? desc,
      IconData icon,
      bool v,
      ValueChanged<bool> set,
    ) => CategoryButton(
      icon: Icon(icon),
      title: Text(tr(title)),
      description: desc == null ? null : Text(tr(desc)),
      action: _Check(v),
      onTap: () => set(!v),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(tr('Chat Input'), small: true),
        CategoryGroup(
          children: [
            toggle(
              'Always show Send Message button',
              'If disabled, the Send Message button will only appear on mobile',
              Icons.send_outlined,
              s.showSendButton,
              (v) => s.showSendButton = v,
            ),
          ],
        ),
        SectionTitle(tr('Text'), small: true),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: const Icon(Icons.format_size),
              title: Text(tr('Font size')),
              description: Text(
                tr(
                  'Scale text throughout the app. System font scaling still applies.',
                ),
              ),
              action: Text('${(s.fontScale * 100).round()}%'),
            ),
            Padding(
              padding: const EdgeInsets.only(
                left: Gap.l + 4,
                right: Gap.sm,
                bottom: Gap.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: s.fontScale,
                      min: 0.8,
                      max: 1.5,
                      divisions: 14,
                      label: '${(s.fontScale * 100).round()}%',
                      onChanged: (v) => s.fontScale = v,
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Reset'),
                    onPressed: s.fontScale == 1.0
                        ? null
                        : () => s.fontScale = 1.0,
                    icon: const Icon(Icons.restart_alt),
                  ),
                ],
              ),
            ),
          ],
        ),
        SectionTitle(tr('Motion'), small: true),
        CategoryGroup(
          children: [
            toggle(
              'Reduce motion',
              'Disable animations and motion effects throughout the app',
              Icons.motion_photos_off_outlined,
              s.reducedMotion,
              (v) => s.reducedMotion = v,
            ),
          ],
        ),
        SectionTitle(tr('Notifications'), small: true),
        CategoryGroup(
          children: [
            toggle(
              'Show unread conversations in server list',
              null,
              Icons.chat_bubble_outline,
              s.showUnreadConversations,
              (v) => s.showUnreadConversations = v,
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------- Notifications ----------------

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final push = context.read<PushService>();
    final sounds = context.read<SoundService>();
    const labels = {
      'message': 'Message Received',
      'mute': 'Mute',
      'unmute': 'Unmute',
      'deafen': 'Deafen',
      'undeafen': 'Undeafen',
      'userJoinVoice': 'User Joined Call',
      'userLeaveVoice': 'User Left Call',
      'streamStart': 'Stream Start',
      'streamEnd': 'Stream End',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CategoryGroup(
          children: [
            if (push.desktopSupported &&
                s.desktopNotifications != 'unsupported')
              CategoryButton(
                icon: const Icon(Icons.notifications_none),
                title: Text(tr('Enable Desktop Notifications')),
                description: Text(
                  isDesktopPlatform || !kIsWeb
                      ? 'Receive notifications while the app is open and in the background.'
                      : 'Receive notifications while the tab is open.',
                ),
                action: _Check(s.desktopNotifications == 'allowed'),
                onTap: () => push.toggleDesktop(context),
              ),
            CategoryButton(
              icon: const Icon(Icons.mark_unread_chat_alt_outlined),
              title: Text(tr('Enable Push Notifications')),
              description: Text(
                tr('Receive push notifications while the app is closed.'),
              ),
              action: _Check(s.pushNotifications == 'allowed'),
              onTap: () => push.togglePush(context),
            ),
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              CategoryButton(
                icon: const Icon(Icons.bolt_outlined),
                title: Text(tr('Keep connection active')),
                description: Text(
                  tr(
                    'Messages arrive instantly, even with the app in the background. Shows a silent ongoing notification.',
                  ),
                ),
                action: _Check(s.realtimeKeepalive),
                onTap: () => s.realtimeKeepalive = !s.realtimeKeepalive,
              ),
          ],
        ),
        if (s.desktopNotifications != 'unsupported' ||
            push.desktopSupported) ...[
          SectionTitle(tr('Sounds')),
          CategoryGroup(
            children: [
              for (final e in labels.entries)
                CategoryButton(
                  title: Text(e.value),
                  action: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.volume_up_outlined, size: 18),
                        tooltip: tr('Play sound'),
                        onPressed: () => sounds.play(e.key, force: true),
                      ),
                      _Check(s.soundEnabled(e.key)),
                    ],
                  ),
                  onTap: () => s.toggleSound(e.key),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

// ---------------- Language ----------------

class LanguagePage extends StatelessWidget {
  const LanguagePage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final langs = {
      for (final l in appLanguages)
        l.code: ('${l.emoji}  ${l.display}', null as String?),
    };
    final lastWeek = DateTime.now().subtract(const Duration(days: 7));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CategoryGroup(
          children: [
            _Select<String>(
              icon: Icons.language,
              title: tr('Select your language'),
              value: langs.containsKey(s.lang) ? s.lang : 'en',
              options: langs,
              onChanged: (v) => s.lang = v,
            ),
          ],
        ),
        _gap(24),
        CategoryGroup(
          children: [
            _Select<String>(
              icon: Icons.calendar_month_outlined,
              title: tr('Date format'),
              value: s.dateFormat,
              options: {
                'DD/MM/YYYY': (
                  'Traditional (DD/MM/YYYY) — ${_fmt(lastWeek, 'DD/MM/YYYY')}',
                  null,
                ),
                'MM/DD/YYYY': (
                  'American (MM/DD/YYYY) — ${_fmt(lastWeek, 'MM/DD/YYYY')}',
                  null,
                ),
                'YYYY-MM-DD': (
                  'ISO Standard (YYYY-MM-DD) — ${_fmt(lastWeek, 'YYYY-MM-DD')}',
                  null,
                ),
              },
              onChanged: (v) => s.dateFormat = v,
            ),
            _Select<String>(
              icon: Icons.schedule,
              title: tr('Time format'),
              value: s.timeFormat,
              options: const {
                'HH:mm': ('24 hours', null),
                'h:mm A': ('12 hours', null),
              },
              onChanged: (v) => s.timeFormat = v,
            ),
          ],
        ),
        _gap(24),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: const Icon(Icons.translate),
              title: Text(tr('Contribute a language')),
              description: Text(
                tr('Help contribute to an existing or new language'),
              ),
              action: const Icon(Icons.open_in_new),
              onTap: () => openUrl(translationsUrl),
            ),
          ],
        ),
      ],
    );
  }

  String _fmt(DateTime t, String f) {
    final d = t.day.toString().padLeft(2, '0'),
        m = t.month.toString().padLeft(2, '0');
    return f == 'MM/DD/YYYY'
        ? '$m/$d/${t.year}'
        : f == 'YYYY-MM-DD'
        ? '${t.year}-$m-$d'
        : '$d/$m/${t.year}';
  }
}

// ---------------- Native (desktop) ----------------

class NativePage extends StatefulWidget {
  const NativePage({super.key});
  @override
  State<NativePage> createState() => _NativePageState();
}

class _NativePageState extends State<NativePage> {
  bool _autostart = false;

  @override
  void initState() {
    super.initState();
    autostartIsEnabled()
        .then((v) {
          if (mounted) setState(() => _autostart = v);
        })
        .catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    Widget toggle(
      String title,
      String desc,
      IconData icon,
      bool v,
      ValueChanged<bool> set,
    ) => CategoryButton(
      icon: Icon(icon),
      title: Text(tr(title)),
      description: Text(tr(desc)),
      action: _Check(v),
      onTap: () => set(!v),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CategoryGroup(
          children: [
            toggle(
              tr('Start with Computer'),
              tr('Launch DawnChat when you log into your computer.'),
              Icons.exit_to_app,
              _autostart,
              (v) async {
                try {
                  await autostartSetEnabled(v);
                  setState(() => _autostart = v);
                } catch (_) {}
              },
            ),
            if (_autostart)
              toggle(
                tr('Start Minimised to Tray'),
                tr('DawnChat will start in the system tray.'),
                Icons.minimize,
                s.startMinimisedToTray,
                (v) => s.startMinimisedToTray = v,
              ),
            toggle(
              tr('Minimise to Tray'),
              tr('Instead of closing, DawnChat will hide in your tray.'),
              Icons.cancel_presentation,
              s.minimiseToTray,
              (v) => s.minimiseToTray = v,
            ),
            toggle(
              tr('Custom window frame'),
              tr('Let DawnChat use its own custom titlebar.'),
              Icons.web_asset,
              s.customFrame,
              (v) => s.customFrame = v,
            ),
          ],
        ),
        _gap(24),
        CategoryGroup(
          children: [
            toggle(
              tr('Discord RPC'),
              tr('Rep DawnChat using Discord rich presence.'),
              Icons.groups_2,
              s.discordRpc,
              (v) => s.discordRpc = v,
            ),
            toggle(
              tr('Spellchecker'),
              tr('Show corrections and suggestions as you type.'),
              Icons.spellcheck,
              s.spellchecker,
              (v) => s.spellchecker = v,
            ),
            toggle(
              tr('Hardware Acceleration'),
              tr('Use the graphics card to improve performance.'),
              Icons.speed,
              s.hardwareAcceleration,
              (v) => s.hardwareAcceleration = v,
            ),
          ],
        ),
        _gap(24),
        FutureBuilder<PackageInfo>(
          future: PackageInfo.fromPlatform(),
          builder: (c, snap) => CategoryGroup(
            children: [
              CategoryButton(
                icon: const Icon(Icons.desktop_windows_outlined),
                title: Text(tr('DawnChat for Desktop')),
                description: Text(
                  'Version: ${appVersionLabel.isNotEmpty ? appVersionLabel : (snap.data?.version ?? '')}',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------- Advanced / diagnostics ----------------

String _megabytes(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';

class AdvancedPage extends StatelessWidget {
  const AdvancedPage({super.key});

  Future<void> _copyDiagnostics(BuildContext context) async {
    final store = context.read<ClientStore>();
    final info = await PackageInfo.fromPlatform();
    final image = imageByteCacheStats();
    final decoded = PaintingBinding.instance.imageCache;
    final session = store.settings.activeSessionFor(store.host);
    final lines = <String>[
      'DawnChat ${info.version}+${info.buildNumber}',
      'platform: ${kIsWeb ? 'web' : defaultTargetPlatform.name}',
      'instance: ${store.host}',
      'user: ${store.me?['_id'] ?? 'not signed in'}',
      'session: ${session?.sessionId.isNotEmpty == true ? session!.sessionId : 'unknown'}',
      'auth: ${store.authState.name}, gateway ready: ${store.ready}',
      'downloaded image bytes: ${image.memoryEntries + image.webEntries} entries, ${_megabytes(image.memoryBytes + image.webBytes)}',
      'decoded images: ${decoded.currentSize} entries, ${_megabytes(decoded.currentSizeBytes)}',
      'image downloads active/queued: ${image.inFlight}',
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (context.mounted) showSnack(context, 'Diagnostics copied');
  }

  Future<void> _clearImageCaches(BuildContext context) async {
    PaintingBinding.instance.imageCache.clear();
    await clearDownloadedImageCaches();
    if (context.mounted) showSnack(context, 'Image caches cleared');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsStore>();
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final image = imageByteCacheStats();
    final decoded = PaintingBinding.instance.imageCache;
    final session = store.settings.activeSessionFor(store.host);

    Widget cb(String t, bool v, ValueChanged<bool> set) => CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: v,
      onChanged: (x) => set(x ?? false),
      title: Text(tr(t)),
    );

    Widget diagnostic(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 400) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(label),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
                SelectableText(value, style: const TextStyle(fontSize: 12)),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 150,
                child: Text(
                  tr(label),
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ),
              Expanded(
                child: SelectableText(
                  value,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          );
        },
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(tr('Advanced behaviour'), small: true),
        cb('Compact mode', s.compactMode, (v) => s.compactMode = v),
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.md),
          child: Text(
            tr(
              'DawnChat Flutter does not currently have hidden experiment flags; only settings that gate real behaviour are shown.',
            ),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
        _gap(12),
        SectionTitle(tr('Diagnostics'), small: true),
        CategoryGroup(
          children: [
            Padding(
              padding: const EdgeInsets.all(Gap.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FutureBuilder<PackageInfo>(
                    future: PackageInfo.fromPlatform(),
                    builder: (context, snap) => diagnostic(
                      'Client',
                      snap.hasData
                          ? '${snap.data!.version}+${snap.data!.buildNumber}'
                          : appVersionLabel,
                    ),
                  ),
                  diagnostic(
                    'Platform',
                    kIsWeb ? 'web' : defaultTargetPlatform.name,
                  ),
                  diagnostic('Instance', store.host ?? 'default'),
                  diagnostic(
                    'User',
                    store.me?['_id'] as String? ?? 'not signed in',
                  ),
                  diagnostic(
                    'Session',
                    session?.sessionId.isNotEmpty == true
                        ? session!.sessionId
                        : 'unknown',
                  ),
                  diagnostic(
                    'Connection',
                    'auth ${store.authState.name}; gateway ready: ${store.ready}',
                  ),
                  diagnostic(
                    'Downloaded images',
                    '${image.memoryEntries + image.webEntries} entries, ${_megabytes(image.memoryBytes + image.webBytes)}; ${image.inFlight} active/queued',
                  ),
                  diagnostic(
                    'Decoded images',
                    '${decoded.currentSize} entries, ${_megabytes(decoded.currentSizeBytes)}',
                  ),
                ],
              ),
            ),
            CategoryButton(
              icon: const Icon(Icons.copy_all_outlined),
              title: Text(tr('Copy diagnostics')),
              description: Text(
                tr('Copies non-secret client, session and cache details.'),
              ),
              onTap: () => _copyDiagnostics(context),
            ),
            CategoryButton(
              icon: const Icon(Icons.cleaning_services_outlined),
              title: Text(tr('Clear image caches')),
              description: Text(
                tr('Clears decoded, memory and disk image caches.'),
              ),
              onTap: () => _clearImageCaches(context),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: Gap.sm),
          child: Text(
            tr(
              'Runtime logs are reported through the configured crash/reporting backend; this build does not keep a persistent local log buffer.',
            ),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

// ---------------- Changelog ----------------

/// Fetches the latest published changelog from the API.
Future<Map<String, dynamic>?> fetchLatestChangelog(ClientStore store) async {
  try {
    final res = await store.api.get('/changelogs') as Map;
    final list = (res['changelogs'] as List?) ?? const [];
    if (list.isEmpty) return null;
    return (list.first as Map).cast<String, dynamic>();
  } catch (_) {
    return null;
  }
}

/// Shows the "What's new" dialog for a changelog entry.
Future<void> showChangelogEntry(
  BuildContext context,
  Map<String, dynamic> data,
) async {
  if (!context.mounted) return;
  final s = context.read<SettingsStore>();
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(data['title'] as String? ?? "What's New"),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (data['published_at'] != null)
                Text(
                  formatDate(
                    s,
                    DateTime.tryParse(data['published_at'] as String)
                            ?.toLocal() ??
                        DateTime.now(),
                  ),
                ),
              if (data['client_version'] != null)
                Text(
                  tr('Version {v}', {'v': data['client_version']}),
                  style: const TextStyle(fontSize: 12),
                ),
              const SizedBox(height: 8),
              RichContent((data['markdown_content'] as String?) ?? ''),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Close'))),
      ],
    ),
  );
}

Future<void> showChangelog(BuildContext context) async {
  final store = context.read<ClientStore>();
  final data = await fetchLatestChangelog(store);
  if (data == null || !context.mounted) return;
  await showChangelogEntry(context, data);
}
