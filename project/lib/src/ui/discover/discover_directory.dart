import 'dart:convert';

import '../../api/api_client.dart';

enum DiscoverKind { servers, bots }

class DiscoverEntry {
  const DiscoverEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.tags,
    required this.count,
    required this.kind,
    this.icon,
    this.banner,
    this.activity,
    this.featuredNew = false,
    this.flags,
  });

  final String id;
  final String name;
  final String description;
  final List<String> tags;
  final int count;
  final DiscoverKind kind;
  final Map<String, dynamic>? icon;
  final Map<String, dynamic>? banner;
  final String? activity;
  final bool featuredNew;
  final dynamic flags;

  String get countLabel => kind == DiscoverKind.servers
      ? count == 1
            ? '1 member'
            : '$count members'
      : count == 1
      ? 'Used in 1 server'
      : 'Used in $count servers';
}

class DiscoverDirectoryPage {
  const DiscoverDirectoryPage({
    required this.kind,
    required this.entries,
    required this.popularTags,
  });

  final DiscoverKind kind;
  final List<DiscoverEntry> entries;
  final List<String> popularTags;
}

class DiscoverDirectoryFormatException implements Exception {
  DiscoverDirectoryFormatException(this.message);
  final String message;
  @override
  String toString() => message;
}

Map<String, dynamic>? _map(dynamic value) =>
    value is Map ? value.cast<String, dynamic>() : null;

List<String> _strings(dynamic value, String field) {
  if (value == null) return const [];
  if (value is! List) {
    throw DiscoverDirectoryFormatException(
      'Discover directory field $field was not a list',
    );
  }
  return [
    for (final item in value)
      if (item is String && item.isNotEmpty) item,
  ];
}

int _count(dynamic value) => value is num ? value.toInt() : 0;

DiscoverEntry _parseEntry(Map<String, dynamic> item, DiscoverKind kind) {
  final profile = _map(item['profile']);
  final id = item['_id'];
  final rawName = kind == DiscoverKind.servers
      ? item['name']
      : item['username'];
  if (id is! String || id.isEmpty || rawName is! String || rawName.isEmpty) {
    throw DiscoverDirectoryFormatException(
      'Discover directory entry was missing its id or name',
    );
  }

  final description = kind == DiscoverKind.servers
      ? item['description']
      : profile?['content'];
  final rawActivity = kind == DiscoverKind.servers
      ? item['activity']
      : item['usage'];

  return DiscoverEntry(
    id: id,
    name: rawName,
    description: description is String ? description : '',
    tags: _strings(item['tags'], 'tags'),
    count: _count(
      kind == DiscoverKind.servers ? item['members'] : item['servers'],
    ),
    kind: kind,
    icon: _map(kind == DiscoverKind.servers ? item['icon'] : item['avatar']),
    banner: _map(
      kind == DiscoverKind.servers ? item['banner'] : profile?['background'],
    ),
    activity: rawActivity is String ? rawActivity : null,
    featuredNew: item['featured_new'] == true,
    flags: item['flags'],
  );
}

/// Parses a decoded first-party Discover API payload.
DiscoverDirectoryPage parseDiscoverJson(dynamic payload, DiscoverKind kind) {
  final root = _map(payload);
  if (root == null) {
    throw DiscoverDirectoryFormatException(
      'Discover directory payload was not an object',
    );
  }

  final key = kind == DiscoverKind.servers ? 'servers' : 'bots';
  final rows = root[key];
  if (rows is! List) {
    throw DiscoverDirectoryFormatException(
      'Discover directory payload did not contain $key',
    );
  }

  return DiscoverDirectoryPage(
    kind: kind,
    popularTags: _strings(root['popular_tags'], 'popular_tags'),
    entries: [
      for (final row in rows)
        () {
          final item = _map(row);
          if (item == null) {
            throw DiscoverDirectoryFormatException(
              'Discover directory entry was not an object',
            );
          }
          return _parseEntry(item, kind);
        }(),
    ],
  );
}

/// Parses the response body returned by the first-party Discover API.
DiscoverDirectoryPage parseDiscoverResponse(String text, DiscoverKind kind) {
  dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    throw DiscoverDirectoryFormatException(
      'Discover directory data could not be decoded',
    );
  }
  return parseDiscoverJson(decoded, kind);
}

Future<DiscoverDirectoryPage> fetchDiscoverPage(
  ApiClient api,
  DiscoverKind kind,
) async {
  final path = kind == DiscoverKind.servers
      ? '/discover/servers'
      : '/discover/bots';
  return parseDiscoverJson(await api.get(path), kind);
}
