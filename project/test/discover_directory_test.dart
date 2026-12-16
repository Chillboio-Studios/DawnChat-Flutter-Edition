import 'dart:convert';

import 'package:dawnchat/src/ui/discover/discover_directory.dart';
import 'package:flutter_test/flutter_test.dart';

String page(Map<String, dynamic> pageProps) =>
    '<html><script id="__NEXT_DATA__" type="application/json">'
    '${jsonEncode({
      'props': {'pageProps': pageProps},
    })}'
    '</script></html>';

void main() {
  test('parses server directory entries and popular tags', () {
    final parsed = parseDiscoverHtml(
      page({
        'popularTags': ['gaming', 'community'],
        'servers': [
          {
            '_id': 'server-id',
            'name': 'DawnChat Lounge',
            'description': 'A place to chat',
            'tags': ['community'],
            'members': 42,
            'activity': 'high',
            'featured_new': true,
            'icon': {'_id': 'icon-id', 'tag': 'icons'},
            'banner': {'_id': 'banner-id', 'tag': 'banners'},
          },
        ],
      }),
      DiscoverKind.servers,
    );

    expect(parsed.popularTags, ['gaming', 'community']);
    expect(parsed.entries, hasLength(1));
    final entry = parsed.entries.single;
    expect(entry.id, 'server-id');
    expect(entry.name, 'DawnChat Lounge');
    expect(entry.countLabel, '42 members');
    expect(entry.icon?['_id'], 'icon-id');
    expect(entry.banner?['_id'], 'banner-id');
    expect(entry.featuredNew, isTrue);
  });

  test('parses bot profile content and usage counts', () {
    final parsed = parseDiscoverHtml(
      page({
        'popularTags': <String>[],
        'bots': [
          {
            '_id': 'bot-id',
            'username': 'helper',
            'profile': {'content': 'Helps out'},
            'tags': ['utility'],
            'servers': 1,
            'usage': 'low',
            'avatar': {'_id': 'avatar-id', 'tag': 'avatars'},
          },
        ],
      }),
      DiscoverKind.bots,
    );

    final entry = parsed.entries.single;
    expect(entry.name, 'helper');
    expect(entry.description, 'Helps out');
    expect(entry.countLabel, 'Used in 1 server');
    expect(entry.icon?['_id'], 'avatar-id');
  });

  test('rejects pages without embedded directory data', () {
    expect(
      () => parseDiscoverHtml('<html>no data</html>', DiscoverKind.servers),
      throwsA(isA<DiscoverDirectoryFormatException>()),
    );
  });
}
