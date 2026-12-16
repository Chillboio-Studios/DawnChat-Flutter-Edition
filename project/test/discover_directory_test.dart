import 'dart:convert';

import 'package:dawnchat/src/ui/discover/discover_directory.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses server directory entries and snake_case popular tags', () {
    final parsed = parseDiscoverJson({
      'popular_tags': ['gaming', 'community'],
      'servers': [
        {
          '_id': 'server-id',
          'name': 'DawnChat Lounge',
          'description': 'A place to chat',
          'tags': ['community'],
          'members': 42,
          'activity': 'high',
          'featured_new': true,
          'flags': {'com.dawnchat.flags.Verified': true},
          'icon': {'_id': 'icon-id', 'tag': 'icons'},
          'banner': {'_id': 'banner-id', 'tag': 'banners'},
        },
      ],
    }, DiscoverKind.servers);

    expect(parsed.popularTags, ['gaming', 'community']);
    expect(parsed.entries, hasLength(1));
    final entry = parsed.entries.single;
    expect(entry.id, 'server-id');
    expect(entry.name, 'DawnChat Lounge');
    expect(entry.description, 'A place to chat');
    expect(entry.count, 42);
    expect(entry.countLabel, '42 members');
    expect(entry.activity, 'high');
    expect(entry.featuredNew, isTrue);
    expect(entry.flags, {'com.dawnchat.flags.Verified': true});
  });

  test('parses bot username, profile content, background, and usage', () {
    final parsed = parseDiscoverJson({
      'popular_tags': <String>[],
      'bots': [
        {
          '_id': 'bot-id',
          'username': 'helper',
          'profile': {
            'content': 'Helps out',
            'background': {'_id': 'background-id', 'tag': 'backgrounds'},
          },
          'tags': ['utility'],
          'servers': 1,
          'usage': 'low',
          'avatar': {'_id': 'avatar-id', 'tag': 'avatars'},
        },
      ],
    }, DiscoverKind.bots);

    final entry = parsed.entries.single;
    expect(entry.id, 'bot-id');
    expect(entry.name, 'helper');
    expect(entry.description, 'Helps out');
    expect(entry.count, 1);
    expect(entry.countLabel, 'Used in 1 server');
    expect(entry.activity, 'low');
    expect(entry.icon?['_id'], 'avatar-id');
    expect(entry.banner?['_id'], 'background-id');
  });

  test('parses a response body', () {
    final parsed = parseDiscoverResponse(
      jsonEncode({
        'popular_tags': ['moderation'],
        'bots': [
          {'_id': 'bot-id', 'username': 'modbot'},
        ],
      }),
      DiscoverKind.bots,
    );

    expect(parsed.popularTags, ['moderation']);
    expect(parsed.entries.single.name, 'modbot');
  });

  test('preserves APIFile tags so api.fileUrl can route media', () {
    final servers = parseDiscoverJson({
      'servers': [
        {
          '_id': 'server-id',
          'name': 'Media test',
          'icon': {'_id': 'icon-id', 'tag': 'icons'},
          'banner': {'_id': 'banner-id', 'tag': 'banners'},
        },
      ],
    }, DiscoverKind.servers).entries.single;
    final bots = parseDiscoverJson({
      'bots': [
        {
          '_id': 'bot-id',
          'username': 'mediabot',
          'avatar': {'_id': 'avatar-id', 'tag': 'avatars'},
          'profile': {
            'background': {'_id': 'background-id', 'tag': 'backgrounds'},
          },
        },
      ],
    }, DiscoverKind.bots).entries.single;

    expect(servers.icon?['tag'], 'icons');
    expect(servers.banner?['tag'], 'banners');
    expect(bots.icon?['tag'], 'avatars');
    expect(bots.banner?['tag'], 'backgrounds');
  });

  test('rejects malformed payloads', () {
    expect(
      () => parseDiscoverResponse('not json', DiscoverKind.servers),
      throwsA(isA<DiscoverDirectoryFormatException>()),
    );
    expect(
      () => parseDiscoverJson({'servers': {}}, DiscoverKind.servers),
      throwsA(isA<DiscoverDirectoryFormatException>()),
    );
    expect(
      () => parseDiscoverJson({
        'servers': [
          {'name': 'missing id'},
        ],
      }, DiscoverKind.servers),
      throwsA(isA<DiscoverDirectoryFormatException>()),
    );
    expect(
      () => parseDiscoverJson({
        'popular_tags': 'gaming',
        'servers': <Map<String, dynamic>>[],
      }, DiscoverKind.servers),
      throwsA(isA<DiscoverDirectoryFormatException>()),
    );
  });
}
