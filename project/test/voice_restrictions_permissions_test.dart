import 'package:dawnchat/src/api/permissions.dart';
import 'package:flutter_test/flutter_test.dart';

const speak = 'com.dawnchat.permissions.Speak';
const video = 'com.dawnchat.permissions.Video';
const shareScreen = 'com.dawnchat.permissions.ShareScreen';
const shareCamera = 'com.dawnchat.permissions.ShareCamera';
const listen = 'com.dawnchat.permissions.Listen';
const send = 'com.dawnchat.permissions.SendMessage';
const view = 'com.dawnchat.permissions.ViewChannel';
const adminKey = 'com.dawnchat.permissions.Administrator';

Map<String, dynamic> voiceServer() => {
  '_id': 'server',
  'owner': 'someone-else',
  'default_permissions': {
    view: true,
    send: true,
    speak: true,
    video: true,
    shareScreen: true,
    shareCamera: true,
    listen: true,
  },
  'roles': <String, dynamic>{},
};

Map<String, dynamic> voiceChannel() => {
  '_id': 'channel',
  'channel_type': 'VoiceChannel',
  'server': 'server',
};

Set<String> permsFor(Map<String, dynamic> member) => channelPermissions(
  channel: voiceChannel(),
  server: voiceServer(),
  member: member,
  userId: 'user',
);

void main() {
  test('member without restriction keys keeps all voice permissions', () {
    final perms = permsFor({'roles': <String>[]});
    expect(perms.contains(speak), isTrue);
    expect(perms.contains(video), isTrue);
    expect(perms.contains(shareScreen), isTrue);
    expect(perms.contains(shareCamera), isTrue);
    expect(perms.contains(listen), isTrue);
  });

  test('can_publish false strips every publishing permission only', () {
    final perms = permsFor({'roles': <String>[], 'can_publish': false});
    expect(perms.contains(speak), isFalse);
    expect(perms.contains(video), isFalse);
    expect(perms.contains(shareScreen), isFalse);
    expect(perms.contains(shareCamera), isFalse);
    // Non-voice and receive-side permissions survive a server mute.
    expect(perms.contains(listen), isTrue);
    expect(perms.contains(send), isTrue);
    expect(perms.contains(view), isTrue);
  });

  test('can_receive false strips listen only', () {
    final perms = permsFor({'roles': <String>[], 'can_receive': false});
    expect(perms.contains(listen), isFalse);
    expect(perms.contains(speak), isTrue);
    expect(perms.contains(video), isTrue);
  });

  test('restrictions apply even to administrators', () {
    final server = voiceServer();
    (server['roles'] as Map<String, dynamic>)['admin'] = <String, dynamic>{
      'rank': 1,
      'permissions': {adminKey: true},
    };
    final perms = channelPermissions(
      channel: voiceChannel(),
      server: server,
      member: {'roles': ['admin'], 'can_publish': false},
      userId: 'user',
    );
    expect(perms.contains(adminKey), isTrue);
    expect(perms.contains(speak), isFalse);
    expect(perms.contains(video), isFalse);
  });

  test('server owner bypasses voice restrictions', () {
    final server = voiceServer()..['owner'] = 'user';
    final perms = channelPermissions(
      channel: voiceChannel(),
      server: server,
      member: {'roles': <String>[], 'can_publish': false},
      userId: 'user',
    );
    expect(perms.contains(speak), isTrue);
    expect(perms.contains(video), isTrue);
  });

  test('server-level calculation applies restrictions too', () {
    final perms = serverPermissions(
      server: voiceServer(),
      member: {'roles': <String>[], 'can_publish': false},
      userId: 'user',
    );
    expect(perms.contains(speak), isFalse);
    expect(perms.contains(listen), isTrue);
  });
}
