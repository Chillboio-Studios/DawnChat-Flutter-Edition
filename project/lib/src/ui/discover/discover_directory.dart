import 'dart:convert';

import '../../api/transport.dart';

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

List<String> _strings(dynamic value) => [
  for (final item in value as List? ?? const [])
    if (item is String && item.isNotEmpty) item,
];

int _count(dynamic value) => value is num ? value.toInt() : 0;

/// Parses the server-rendered data embedded by the external Discover service.
///
/// The public directory is intentionally not part of the DawnChat API. The
/// web client embeds the service in an iframe; this parser consumes the same
/// public page payload so the Flutter client can render the directory itself.
DiscoverDirectoryPage parseDiscoverHtml(String html, DiscoverKind kind) {
  final match = RegExp(
    r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
    dotAll: true,
  ).firstMatch(html);
  if (match == null) {
    throw DiscoverDirectoryFormatException(
      'Discover directory data was not found',
    );
  }

  dynamic decoded;
  try {
    decoded = jsonDecode(match.group(1)!);
  } catch (_) {
    throw DiscoverDirectoryFormatException(
      'Discover directory data could not be decoded',
    );
  }
  final pageProps = _map(_map(decoded)?['props'])?['pageProps'];
  final props = _map(pageProps);
  if (props == null) {
    throw DiscoverDirectoryFormatException(
      'Discover directory payload was incomplete',
    );
  }

  final key = kind == DiscoverKind.servers ? 'servers' : 'bots';
  final rows = props[key] as List?;
  if (rows == null) {
    throw DiscoverDirectoryFormatException(
      'Discover directory payload did not contain $key',
    );
  }

  return DiscoverDirectoryPage(
    kind: kind,
    popularTags: _strings(props['popularTags']),
    entries: [
      for (final row in rows.whereType<Map>())
        () {
          final item = row.cast<String, dynamic>();
          final profile = _map(item['profile']);
          return DiscoverEntry(
            id: item['_id'] as String? ?? '',
            name: (item['name'] ?? item['username'] ?? 'Untitled') as String,
            description:
                (item['description'] ?? profile?['content'] ?? '') as String,
            tags: _strings(item['tags']),
            count: _count(item['members'] ?? item['servers']),
            kind: kind,
            icon: _map(item['icon'] ?? item['avatar']),
            banner: _map(item['banner'] ?? profile?['background']),
            activity: (item['activity'] ?? item['usage']) as String?,
            featuredNew: item['featured_new'] == true,
            flags: item['flags'],
          );
        }(),
    ]..removeWhere((entry) => entry.id.isEmpty || entry.name.isEmpty),
  );
}

Future<DiscoverDirectoryPage> fetchDiscoverPage(
  String baseUrl,
  DiscoverKind kind,
) async {
  final base = Uri.parse(baseUrl);
  final path = kind == DiscoverKind.servers
      ? '/discover/servers'
      : '/discover/bots';
  final uri = base.replace(path: path, query: 'embedded=true');
  final response = await sendRequest('GET', uri.toString());
  if (response.status < 200 || response.status >= 300) {
    throw DiscoverDirectoryFormatException(
      'Discover is unavailable right now (HTTP ${response.status})',
    );
  }
  return parseDiscoverHtml(response.text, kind);
}
