import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../api/client_store.dart';
import '../../../core/i18n.dart';
import '../../../theme/tokens.dart';
import '../../net_image.dart';
import '../../widgets.dart';
import '../admin_base.dart';
import '../user_dialog.dart';

/// User directory with search, filters and a full detail editor.
/// [staffOnly] restricts the list to users with admin access;
/// [focusUserId] opens that user's detail automatically (deep links).
class UsersView extends StatefulWidget {
  const UsersView({
    super.key,
    this.staffOnly = false,
    this.deletedOnly = false,
    this.disabledOnly = false,
    this.focusUserId,
  });
  final bool staffOnly;
  final bool deletedOnly;
  final bool disabledOnly;
  final String? focusUserId;

  @override
  State<UsersView> createState() => UsersViewState();
}

class UsersViewState extends State<UsersView> {
  final _search = TextEditingController();
  bool _bannedOnly = false;
  bool _staffOnly = false;
  bool _deletedOnly = false;
  bool _disabledOnly = false;
  bool _botsOnly = false;
  List<Map<String, dynamic>>? _users;
  String? _error;
  String? _focused;

  @override
  void initState() {
    super.initState();
    _staffOnly = widget.staffOnly;
    _deletedOnly = widget.deletedOnly;
    _disabledOnly = widget.disabledOnly;
    _focused = widget.focusUserId;
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<ClientStore>().api.get(
        '/admin/users',
        query: {
          if (_search.text.trim().isNotEmpty) 'q': _search.text.trim(),
          if (_bannedOnly) 'banned': 'true',
          if (_staffOnly) 'staff': 'true',
          'deleted': _deletedOnly ? 'true' : 'false',
          if (!widget.deletedOnly)
            'disabled': _disabledOnly ? 'true' : 'false',
          if (_botsOnly) 'bot': 'true',
          'limit': '200',
        },
      ) as List;
      if (mounted) {
        setState(() {
          _users = r.map((e) => (e as Map).cast<String, dynamic>()).toList();
          _error = null;
        });
        if (_focused != null) {
          final id = _focused!;
          _focused = null;
          final match = _users!.where((u) => '${u['_id']}' == id);
          if (match.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => openUser(match.first),
            );
          } else {
            // Not in the current filtered page — fetch directly.
            _openById(id);
          }
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _openById(String id) async {
    try {
      final u = await context.read<ClientStore>().api.get(
        '/admin/users/$id',
      ) as Map;
      if (mounted) openUser(u.cast<String, dynamic>());
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    }
  }

  static bool isBanned(Map<String, dynamic> u) => adminUserIsBanned(u);
  static bool isDisabled(Map<String, dynamic> u) => adminUserIsDisabled(u);

  Future<void> openUser(Map<String, dynamic> u) async {
    await showAdminUserDialog(context, u, onChanged: _load);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final users = _users;
    final canEdit = store.canAdmin(ClientStore.adminEditUsers);
    final canBan = store.canAdmin(ClientStore.adminBanUsers);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdminPageHeader(
          title: widget.staffOnly
              ? 'Staff'
              : widget.deletedOnly
              ? 'Deleted Accounts'
              : widget.disabledOnly
              ? 'Disabled Accounts'
              : 'User Directory',
          subtitle: widget.staffOnly
              ? 'Manage administrator permissions'
              : widget.deletedOnly
              ? 'Deleted users and bots'
              : widget.disabledOnly
              ? 'Suspended or disabled accounts'
              : 'Search and manage platform users',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: tr(
                      'Search, or filters: deleted: -disabled banned: staff: bot:',
                    ),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _load(),
                ),
              ),
              FilterChip(
                label: Text(tr('Banned')),
                selected: _bannedOnly,
                onSelected: (v) {
                  setState(() => _bannedOnly = v);
                  _load();
                },
              ),
              FilterChip(
                label: Text(tr('Staff')),
                selected: _staffOnly,
                onSelected: (v) {
                  setState(() => _staffOnly = v);
                  _load();
                },
              ),
              FilterChip(
                label: Text(tr('Deleted')),
                selected: _deletedOnly,
                onSelected: widget.deletedOnly
                    ? null
                    : (v) {
                        setState(() => _deletedOnly = v);
                        _load();
                      },
              ),
              FilterChip(
                label: Text(tr('Disabled')),
                selected: _disabledOnly,
                onSelected: widget.disabledOnly || widget.deletedOnly
                    ? null
                    : (v) {
                        setState(() => _disabledOnly = v);
                        _load();
                      },
              ),
              FilterChip(
                label: Text(tr('Bots')),
                selected: _botsOnly,
                onSelected: (v) {
                  setState(() => _botsOnly = v);
                  _load();
                },
              ),
              FilledButton.tonal(
                onPressed: _load,
                child: Text(tr('Search')),
              ),
            ],
          ),
        ),
        const SizedBox(height: Gap.sm),
        Expanded(
          child: _error != null
              ? adminEmptyOrError(_error, false, '')
              : users == null
              ? const Center(child: CircularProgressIndicator())
              : users.isEmpty
              ? adminEmptyOrError(null, false, tr('No users found.'))
              : AdminListScaffold(
                  children: [
                    for (final u in users)
                      CategoryButton(
                        icon: NetImage(
                          store.api.fileUrl(
                                'avatars',
                                u['avatar'] as Map?,
                                width: 96,
                              ) ??
                              '',
                          width: 24,
                          height: 24,
                        ),
                        title: Text('${u['username']}#${u['discriminator']}'),
                        description: Text(
                          '${u['display_name'] ?? ''}'
                          '${isBanned(u) ? ' • ${tr('BANNED')}' : ''}'
                          '${isDisabled(u) ? ' • ${tr('Suspended')}' : ''}'
                          '${u['privileged'] == true ? ' • ⭐' : ''}'
                          '${((u['admin_permissions'] as Map?) ?? const {}).values.any((v) => v == true) ? ' • ${tr('Staff')}' : ''}',
                        ),
                        action: canEdit || canBan
                            ? const Icon(Icons.chevron_right)
                            : null,
                        onTap: () => openUser(u),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Moderation standing panel — ban records, suspension state, strikes,
/// with suspend/unsuspend actions.
