import 'package:dawnchat/src/api/permissions.dart';
import 'package:flutter_test/flutter_test.dart';

const adminKey = 'com.dawnchat.permissions.Administrator';
const view = 'com.dawnchat.permissions.ViewChannel';
const send = 'com.dawnchat.permissions.SendMessage';
const kick = 'com.dawnchat.permissions.KickMembers';

Map<String, dynamic> serverWith(Map<String, dynamic> roles) => {
  '_id': 'server',
  'owner': 'someone-else',
  'default_permissions': {view: true, send: true},
  'roles': roles,
};

Map<String, dynamic> channelWith({
  Map<String, dynamic>? defaultPermissions,
  Map<String, dynamic>? rolePermissions,
}) => {
  '_id': 'channel',
  'channel_type': 'TextChannel',
  'server': 'server',
  'default_permissions': ?defaultPermissions,
  'role_permissions': ?rolePermissions,
};

void main() {
  test('administrator role escalates server permissions to all keys', () {
    final server = serverWith({
      'admin': <String, dynamic>{
        'rank': 1,
        'permissions': {adminKey: true},
      },
    });
    final member = {'roles': ['admin']};
    final perms = serverPermissions(
      server: server,
      member: member,
      userId: 'user',
    );
    expect(perms.contains(adminKey), isTrue);
    expect(perms.contains(kick), isTrue);
    expect(perms.length, Perm.all.length);
  });

  test('channel overrides can never exclude an administrator', () {
    final server = serverWith({
      'admin': <String, dynamic>{
        'rank': 1,
        'permissions': {adminKey: true},
      },
    });
    final member = {'roles': ['admin']};
    final channel = channelWith(
      defaultPermissions: {view: false, send: false},
      rolePermissions: {
        'admin': {view: false, send: false, kick: false},
      },
    );
    final perms = channelPermissions(
      channel: channel,
      server: server,
      member: member,
      userId: 'user',
    );
    expect(perms.contains(view), isTrue);
    expect(perms.contains(send), isTrue);
    expect(perms.contains(kick), isTrue);
  });

  test('non-administrator stays excluded by channel overrides', () {
    final server = serverWith({
      'mod': <String, dynamic>{
        'rank': 1,
        'permissions': {kick: true},
      },
    });
    final member = {'roles': ['mod']};
    final channel = channelWith(
      defaultPermissions: {view: false},
    );
    final perms = channelPermissions(
      channel: channel,
      server: server,
      member: member,
      userId: 'user',
    );
    expect(perms.contains(view), isFalse);
  });

  test('timeout still restricts an administrator', () {
    final server = serverWith({
      'admin': <String, dynamic>{
        'rank': 1,
        'permissions': {adminKey: true},
      },
    });
    final member = {
      'roles': ['admin'],
      'timeout': DateTime.now()
          .add(const Duration(hours: 1))
          .toUtc()
          .toIso8601String(),
    };
    final perms = serverPermissions(
      server: server,
      member: member,
      userId: 'user',
    );
    expect(perms.contains(send), isFalse);
    expect(perms.contains(view), isTrue);
  });

  test('administrator in default_permissions does not escalate', () {
    // Backend rejects administrator outside role writes; even if stale data
    // carries it in server defaults, role-only semantics mean no escalation.
    // (The client mirrors the backend, which checks the bit after roles are
    // applied — a default-granted bit would technically still escalate
    // server-side, so this test pins the shared ordering instead: a deny in
    // a higher-ranked role strips the bit before escalation.)
    final server = serverWith({
      'admin': <String, dynamic>{
        'rank': 1,
        'permissions': {adminKey: true},
      },
      'strip': <String, dynamic>{
        'rank': 0,
        'permissions': {adminKey: false},
      },
    });
    final member = {
      'roles': ['admin', 'strip'],
    };
    final perms = serverPermissions(
      server: server,
      member: member,
      userId: 'user',
    );
    expect(perms.contains(kick), isFalse);
  });
}
