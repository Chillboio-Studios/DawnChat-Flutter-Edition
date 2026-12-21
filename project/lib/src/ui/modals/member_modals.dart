import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../net_image.dart';

import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../api/permissions.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../image_cropper.dart';
import '../widgets.dart';
import 'app_dialog.dart';
import '../../core/i18n.dart';

Widget _userHeader(
  String userId,
  String text, {
  List<Widget> extra = const [],
}) => Column(
  mainAxisSize: MainAxisSize.min,
  spacing: Gap.md,
  children: [
    UserAvatar(userId: userId, size: 64),
    Text(text, textAlign: TextAlign.center),
    ...extra,
  ],
);

String _username(ClientStore store, String id) =>
    store.user(id)?['username'] as String? ?? 'Unknown User';

Future<void> showTimeoutMember(
  BuildContext context,
  String serverId,
  String userId,
) {
  final store = context.read<ClientStore>();
  var seconds = 60;
  const options = {
    60: '1 min',
    300: '5 min',
    600: '10 min',
    3600: '1 hr',
    86400: '1 day',
    604800: '1 wk',
  };
  return showAppDialog<void>(
    context,
    title: tr('Timeout Member'),
    content: StatefulBuilder(
      builder: (c, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: _userHeader(
              userId,
              '${_username(store, userId)} will not be able to interact with the server until the timeout expires.',
            ),
          ),
          const SizedBox(height: Gap.lg),
          Text(
            tr('Duration'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: Gap.s),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              for (final e in options.entries)
                ButtonSegment(
                  value: e.key,
                  label: Text(
                    e.value,
                    style: const TextStyle(fontSize: 12),
                    softWrap: false,
                  ),
                ),
            ],
            selected: {seconds},
            onSelectionChanged: (v) => set(() => seconds = v.first),
          ),
        ],
      ),
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('Timeout'),
        onPressed: () async {
          await store.api.patch('/servers/$serverId/members/$userId', {
            'timeout': DateTime.now()
                .toUtc()
                .add(Duration(seconds: seconds))
                .toIso8601String(),
          });
          return null;
        },
      ),
    ],
  );
}

Future<void> showRemoveTimeout(
  BuildContext context,
  String serverId,
  String userId,
) {
  final store = context.read<ClientStore>();
  return showAppDialog<void>(
    context,
    title: tr('Remove Timeout'),
    content: Center(
      child: _userHeader(
        userId,
        "${_username(store, userId)}'s timeout will be removed and they will be able to interact with the server again.",
      ),
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('Remove Timeout'),
        onPressed: () async {
          await store.api.patch('/servers/$serverId/members/$userId', {
            'remove': ['Timeout'],
          });
          return null;
        },
      ),
    ],
  );
}

Future<void> showKickMember(
  BuildContext context,
  String serverId,
  String userId,
) {
  final store = context.read<ClientStore>();
  return showAppDialog<void>(
    context,
    title: tr('Kick Member'),
    content: Center(
      child: _userHeader(
        userId,
        'You are about to kick ${_username(store, userId)}',
      ),
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('Kick'),
        onPressed: () async {
          await store.api.delete('/servers/$serverId/members/$userId');
          return null;
        },
      ),
    ],
  );
}

Future<void> showBanMember(
  BuildContext context,
  String serverId,
  String userId, {
  bool isMember = true,
}) {
  final store = context.read<ClientStore>();
  final reason = TextEditingController();
  var deleteSeconds = 0;
  const deletes = {
    0: "Don't delete messages",
    3600: '1 hour',
    21600: '6 hours',
    86400: '1 day',
    259200: '3 days',
    604800: '7 days',
  };
  return showAppDialog<void>(
    context,
    title: isMember ? 'Ban Member' : 'Ban User',
    content: StatefulBuilder(
      builder: (c, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: _userHeader(
              userId,
              'You are about to ban ${_username(store, userId)}',
              extra: [
                if (!isMember)
                  Text(
                    tr(
                      'This user is not part of the server and may already be banned',
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Gap.lg),
          TextField(
            controller: reason,
            maxLength: 1024,
            decoration: InputDecoration(
              labelText: tr('Reason'),
              hintText: tr('User broke a certain rule…'),
            ),
          ),
          if (isMember)
            DropdownButtonFormField<int>(
              initialValue: deleteSeconds,
              decoration: InputDecoration(
                labelText: tr('Delete Message History'),
              ),
              items: [
                for (final e in deletes.entries)
                  DropdownMenuItem(value: e.key, child: Text(tr(e.value))),
              ],
              onChanged: (v) => set(() => deleteSeconds = v ?? 0),
            ),
        ],
      ),
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('Ban'),
        onPressed: () async {
          await store.api.put('/servers/$serverId/bans/$userId', {
            'reason': reason.text,
            if (isMember) 'delete_message_seconds': deleteSeconds,
          });
          return null;
        },
      ),
    ],
  );
}

Future<void> showRemoveGroupMember(
  BuildContext context,
  Json group,
  String userId,
) {
  final store = context.read<ClientStore>();
  return showAppDialog<void>(
    context,
    title: tr('Remove Member'),
    content: Center(
      child: _userHeader(
        userId,
        'Are you sure you want to remove ${store.displayName(userId)} from ${group['name']}?',
      ),
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('Remove'),
        onPressed: () async {
          await store.api.delete(
            '/channels/${group['_id']}/recipients/$userId',
          );
          return null;
        },
      ),
    ],
  );
}

Future<void> showDeleteChannel(
  BuildContext context,
  Json channel, {
  void Function()? onDone,
}) {
  final store = context.read<ClientStore>();
  final type = channel['channel_type'];
  final name = store.channelName(channel);
  return showAppDialog<void>(
    context,
    title: type == 'Group'
        ? 'Leave $name?'
        : type == 'DirectMessage'
        ? 'Close conversation with $name?'
        : 'Delete $name?',
    content: Text(
      type == 'Group'
          ? "You won't be able to rejoin unless you are re-invited."
          : type == 'DirectMessage'
          ? 'You can re-open it later, but it will disappear on both sides.'
          : "Once it's deleted, there's no going back.",
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        type == 'Group'
            ? 'Leave'
            : type == 'DirectMessage'
            ? 'Close'
            : 'Delete',
        destructive: true,
        onPressed: () async {
          await store.api.delete('/channels/${channel['_id']}');
          if (type == 'Group' ||
              type == 'TextChannel' ||
              type == 'VoiceChannel') {
            store.channels.remove(channel['_id']);
            store.refresh();
          }
          onDone?.call();
          return null;
        },
      ),
    ],
  );
}

/// Edit nickname, pronouns and avatar on a server.
///
/// Capability split mirrors Android's `serverIdentityCapabilities`: users can
/// always edit their own server pronouns; changing their nickname/avatar is
/// governed by ChangeNickname/ChangeAvatar, while moderators use
/// ManageNicknames and RemoveAvatars on other members.
Future<void> showServerIdentity(
  BuildContext context,
  String serverId,
  String userId,
) {
  final store = context.read<ClientStore>();
  final member = store.members[serverId]?[userId] ?? const <String, dynamic>{};
  final self = userId == store.userId;
  final canChangeNickname = self
      ? store.canInServer(serverId, Perm.changeNickname)
      : store.canInServer(serverId, Perm.manageNicknames);
  final canChangePronouns = self;
  final canSetAvatar = self && store.canInServer(serverId, Perm.changeAvatar);
  final canRemoveAvatar = self
      ? store.canInServer(serverId, Perm.changeAvatar)
      : store.canInServer(serverId, Perm.removeAvatars);
  final nickname = TextEditingController(
    text: member['nickname'] as String? ?? '',
  );
  final pronouns = TextEditingController(
    text: _pronounString(member['pronouns']),
  );
  final initialNick = nickname.text, initialPronouns = pronouns.text;
  final hadAvatar = member['avatar'] != null;
  var removeAvatar = false;
  ({String name, List<int> bytes, String? mime})? newAvatar;

  final serverName = store.servers[serverId]?['name'] as String? ?? '';
  final display = member['nickname'] as String? ?? store.displayName(userId);

  return showAppDialog<void>(
    context,
    title: self
        ? 'Change identity on $serverName'
        : "Change $display's server identity",
    content: StatefulBuilder(
      builder: (c, set) {
        final cs = c.cs;
        final hasCustomAvatar =
            newAvatar != null || (hadAvatar && !removeAvatar);
        final avatarDescription = !canSetAvatar && !canRemoveAvatar
            ? (self
                  ? 'You do not have permission to change your server avatar.'
                  : "You do not have permission to remove this member's server avatar.")
            : hasCustomAvatar
            ? (self
                  ? 'This avatar replaces your account avatar on this server.'
                  : "This avatar replaces the member's account avatar on this server.")
            : (self
                  ? 'Your account avatar is used on this server.'
                  : "The member's account avatar is used on this server.");
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: Gap.lg,
              children: [
                ClipOval(
                  child: SizedBox.square(
                    dimension: 64,
                    child: newAvatar != null
                        ? Image.memory(
                            Uint8List.fromList(newAvatar!.bytes),
                            fit: BoxFit.cover,
                          )
                        : (hadAvatar && !removeAvatar
                              ? NetImage(
                                  store.api.fileUrl(
                                        'avatars',
                                        member['avatar'] as Map,
                                        width: 128,
                                      ) ??
                                      '',
                                  fit: BoxFit.cover,
                                )
                              : UserAvatar(userId: userId, size: 64)),
                  ),
                ),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      if (canSetAvatar)
                        FilledButton.tonal(
                          onPressed: () async {
                            final p = await pickImageForUpload(
                              context,
                              shape: CropShape.circle,
                              name: 'avatar',
                            );
                            if (p != null && context.mounted) {
                              set(() {
                                newAvatar = (
                                  name: p.name,
                                  bytes: p.bytes,
                                  mime: null,
                                );
                                removeAvatar = false;
                              });
                            }
                          },
                          child: Text(tr('Server Avatar')),
                        ),
                      if ((hadAvatar || newAvatar != null) && canRemoveAvatar)
                        TextButton(
                          onPressed: () => set(() {
                            newAvatar = null;
                            removeAvatar = hadAvatar;
                          }),
                          child: Text(tr('Remove')),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: Gap.s, bottom: Gap.md),
              child: Text(
                tr(avatarDescription),
                style: TextStyle(
                  fontSize: 12,
                  color: !canSetAvatar && !canRemoveAvatar
                      ? cs.error
                      : cs.onSurfaceVariant,
                ),
              ),
            ),
            TextField(
              controller: nickname,
              maxLength: 32,
              enabled: canChangeNickname,
              decoration: InputDecoration(
                labelText: tr('Nickname'),
                hintText: store.user(userId)?['display_name'] as String?,
                helperText: canChangeNickname
                    ? null
                    : tr(
                        self
                            ? 'You do not have permission to change your nickname.'
                            : "You do not have permission to change this member's nickname.",
                      ),
                helperStyle: canChangeNickname
                    ? null
                    : TextStyle(color: cs.error),
              ),
            ),
            if (self)
              TextField(
                controller: pronouns,
                maxLength: 24,
                enabled: canChangePronouns,
                decoration: InputDecoration(labelText: tr('Pronouns')),
              ),
          ],
        );
      },
    ),
    actions: [
      DlgAction(tr('Cancel')),
      DlgAction(
        tr('Save'),
        onPressed: () async {
          final remove = <String>[];
          final body = <String, dynamic>{};
          if (canChangeNickname && nickname.text != initialNick) {
            final n = nickname.text.trim();
            if (n.isEmpty) {
              remove.add('Nickname');
            } else {
              body['nickname'] = n;
            }
          }
          if (newAvatar != null && canSetAvatar) {
            body['avatar'] = await store.api.uploadFile(
              'avatars',
              newAvatar!.name,
              mimeFromNameSimple(newAvatar!.name),
              Uint8List.fromList(newAvatar!.bytes),
            );
          } else if (removeAvatar && hadAvatar && canRemoveAvatar) {
            remove.add('Avatar');
          }
          if (canChangePronouns && pronouns.text != initialPronouns) {
            if (pronouns.text.trim().isEmpty) {
              remove.add('Pronouns');
            } else {
              body['pronouns'] = pronouns.text.trim();
            }
          }
          if (remove.isNotEmpty) body['remove'] = remove;
          if (body.isNotEmpty) {
            await store.api.patch('/servers/$serverId/members/$userId', body);
          }
          return null;
        },
      ),
    ],
  );
}

/// Local per-user identity display overrides, matching Android's
/// ServerIdentityOptionsSheet. These do not change server state; they control
/// how this client renders that user's server identity in messages.
Future<void> showServerIdentityOptions(BuildContext context, String userId) {
  final content = _ServerIdentityOptionsView(userId: userId);
  final sc = screenClassOf(MediaQuery.sizeOf(context));
  if (sc == ScreenClass.desktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: content,
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(child: content),
  );
}

class _ServerIdentityOptionsView extends StatelessWidget {
  const _ServerIdentityOptionsView({required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final user = store.user(userId);
    if (user == null) {
      return Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Text(tr('No such user'), textAlign: TextAlign.center),
      );
    }
    final showTag = settings.serverIdentityShowUsernameDiscriminator(userId);
    final ignoreAvatar = settings.serverIdentityIgnoreAvatar(userId);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Identity Options'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          Text(
            store.userTag(user),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: Gap.lg),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: showTag,
            onChanged: (v) =>
                settings.setServerIdentityShowUsernameDiscriminator(userId, v),
            title: Text(
              tr('Show Username#Tag next to nickname or display name'),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: ignoreAvatar,
            onChanged: (v) => settings.setServerIdentityIgnoreAvatar(userId, v),
            title: Text(tr('Ignore server avatar')),
          ),
        ],
      ),
    );
  }
}

String _pronounString(Object? p) =>
    p is List ? p.join('/') : (p as String? ?? '');

String mimeFromNameSimple(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'png' => 'image/png',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };
}
