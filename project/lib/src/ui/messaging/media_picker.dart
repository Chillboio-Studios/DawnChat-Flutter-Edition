import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../net_image.dart';

import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/emoji_data.dart';
import '../../core/links.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../menus/context_menu.dart';
import '../widgets.dart';
import 'embeds.dart';
import 'info_sheets.dart';
import 'markdown_view.dart';
import '../../core/i18n.dart';

const _klipyKeyOverride = String.fromEnvironment('KLIPY_API_KEY');
// Public KLIPY API token — safe to embed (the web client ships it openly).
// A --dart-define=KLIPY_API_KEY=<key> build still overrides this.
const _klipyKeyDefault =
    'SHu3jVbW8CNALpcbAPW8DeamCPrdXINtj4RtNrv5Q8GIHWX11gfsnUUE7B7mLz4f';
final _klipyKey = _klipyKeyOverride.isNotEmpty
    ? _klipyKeyOverride
    : _klipyKeyDefault;
const _gifboxDismissKey = 'gifbox-explainer-dismissed';
const _featuredFilter = 'trending';
const _gifPageSize = 30;
const _maxTileHeightRatio = 2.0;

enum PickerTab { gif, emoji }

/// Floating GIF/emoji picker anchored above [anchor] (the `CompositionMediaPicker`).
Future<void> showMediaPicker(
  BuildContext context, {
  required Rect anchor,
  required PickerTab tab,
  String? serverId,
  required void Function(String text) onText,
  required void Function(String content) onMessage,
}) {
  final store = context.read<ClientStore>();
  final settings = context.read<SettingsStore>();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close picker',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 200),
    transitionBuilder: (c, a, _, child) =>
        FadeTransition(opacity: a, child: child),
    pageBuilder: (c, _, _) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: _PickerHost(
        anchor: anchor,
        initial: tab,
        serverId: serverId,
        onText: onText,
        onMessage: onMessage,
      ),
    ),
  );
}

class _PickerHost extends StatefulWidget {
  const _PickerHost({
    required this.anchor,
    required this.initial,
    required this.serverId,
    required this.onText,
    required this.onMessage,
  });
  final Rect anchor;
  final PickerTab initial;
  final String? serverId;
  final void Function(String) onText, onMessage;
  @override
  State<_PickerHost> createState() => _PickerHostState();
}

class _PickerHostState extends State<_PickerHost> {
  late PickerTab tab = widget.initial;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final phone = screenClassOf(size) == ScreenClass.phone;
    const w = 400.0, h = 400.0;
    final cs = context.cs;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    double left, top;
    if (phone || widget.anchor.right - w < 0 || widget.anchor.top - h - 5 < 0) {
      left = size.width - w;
      top = size.height - h - bottomInset;
    } else {
      left = widget.anchor.right - w;
      top = widget.anchor.top - h - 5;
    }
    left = left.clamp(0, (size.width - w).clamp(0, double.infinity));
    final panel = Container(
      width: phone ? size.width : w,
      height: h,
      padding: const EdgeInsets.symmetric(vertical: Gap.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: br(Radius_.lg),
        boxShadow: [BoxShadow(color: cs.shadow, blurRadius: 3)],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 2,
            children: [
              _Seg(
                'GIFs',
                tab == PickerTab.gif,
                () => setState(() => tab = PickerTab.gif),
                start: true,
              ),
              _Seg(
                'Emoji',
                tab == PickerTab.emoji,
                () => setState(() => tab = PickerTab.emoji),
                start: false,
              ),
            ],
          ),
          const SizedBox(height: Gap.md),
          Expanded(
            child: tab == PickerTab.gif
                ? _GifPicker(
                    onMessage: (c) {
                      Navigator.pop(context);
                      widget.onMessage(c);
                    },
                  )
                : _EmojiPicker(
                    serverId: widget.serverId,
                    onText: widget.onText,
                  ),
          ),
        ],
      ),
    );
    return Stack(
      children: [
        Positioned(
          left: phone ? 0 : left,
          top: phone ? top : top,
          child: Material(type: MaterialType.transparency, child: panel),
        ),
      ],
    );
  }
}

class _Seg extends StatelessWidget {
  const _Seg(this.label, this.active, this.onTap, {required this.start});
  final String label;
  final bool active, start;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Material(
      color: active ? cs.secondaryContainer : Colors.transparent,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: cs.outline),
        borderRadius: BorderRadius.horizontal(
          left: Radius.circular(start ? 20 : 4),
          right: Radius.circular(start ? 4 : 20),
        ),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w500,
              color: active ? cs.onSecondaryContainer : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

// ----- emoji -----

sealed class _Item {}

class _Custom extends _Item {
  _Custom(this.emoji);
  final Json emoji;
}

class _Unicode extends _Item {
  _Unicode(this.name, this.text);
  final String name, text;
}

final _customEmojiIdRe = RegExp(r'^[0-9A-Z]{26}$');

bool _isCustomEmoji(String id) => _customEmojiIdRe.hasMatch(id);

String _emojiIdOf(_Item item) {
  if (item is _Custom) return item.emoji['_id'] as String;
  if (item is _Unicode) return item.name;
  return '';
}

class _EmojiPicker extends StatefulWidget {
  const _EmojiPicker({required this.serverId, required this.onText});
  final String? serverId;
  final void Function(String) onText;
  @override
  State<_EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<_EmojiPicker> {
  final _filter = TextEditingController();
  final _scroll = ScrollController();
  final _sectionKeys = <String, GlobalKey>{};
  final _fetchedEmojis = <String, Json>{};
  final _fetchingEmojis = <String>{};
  final _failedEmojis = <String>{};
  final _usageRecordedAt = <String, DateTime>{};
  EmojiData? data = EmojiData.loaded;
  _Item? hovered;

  @override
  void initState() {
    super.initState();
    if (data == null) {
      EmojiData.load().then((d) {
        if (mounted) setState(() => data = d);
      });
    }
  }

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<Json> _emojisOf(ClientStore store, String serverId) => store
      .emojis
      .values
      .where((e) => (e['parent'] as Map?)?['id'] == serverId)
      .toList();

  Json? _customEmoji(ClientStore store, String id) =>
      store.emojis[id] ?? _fetchedEmojis[id];

  EmojiDef? _unicodeEmoji(EmojiData data, String id) {
    final byName = data.byShorthand[id];
    if (byName != null) return byName;
    for (final emoji in data.dedupe) {
      if (emoji.emoji == id) return emoji;
    }
    return null;
  }

  void _fetchMissingCustomEmojis(
    ClientStore store,
    Iterable<String> ids,
  ) {
    for (final id in ids) {
      if (!_isCustomEmoji(id) ||
          _customEmoji(store, id) != null ||
          _fetchingEmojis.contains(id) ||
          _failedEmojis.contains(id)) {
        continue;
      }
      _fetchingEmojis.add(id);
      () async {
        try {
          final value = await store.api.get('/custom/emoji/$id');
          if (value is Map) {
            _fetchedEmojis[id] = value.cast<String, dynamic>();
          } else {
            _failedEmojis.add(id);
          }
        } catch (_) {
          _failedEmojis.add(id);
        } finally {
          _fetchingEmojis.remove(id);
          if (mounted) setState(() {});
        }
      }();
    }
  }

  List<_Item> _itemsForIds(
    ClientStore store,
    EmojiData data,
    Iterable<String> ids,
  ) {
    final out = <_Item>[];
    for (final id in ids) {
      if (_isCustomEmoji(id)) {
        final emoji = _customEmoji(store, id);
        if (emoji != null) out.add(_Custom(emoji));
      } else {
        final emoji = _unicodeEmoji(data, id);
        if (emoji != null) {
          out.add(_Unicode(emoji.shorthands.first, emoji.emoji));
        }
      }
    }
    return out;
  }

  void _recordUse(SettingsStore settings, String id) {
    final now = DateTime.now();
    final last = _usageRecordedAt[id];
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 1000)) {
      return;
    }
    _usageRecordedAt[id] = now;
    settings.recordEmojiUse(id);
  }

  void _toggle(SettingsStore settings, _Item item) {
    final id = _emojiIdOf(item);
    if (id.isNotEmpty) settings.toggleFavouriteEmoji(id);
  }

  void _menu(
    BuildContext context,
    SettingsStore settings,
    _Item item,
    Offset position,
  ) {
    final id = _emojiIdOf(item);
    if (id.isEmpty) return;
    final favourite = settings.isFavouriteEmoji(id);
    showContextMenu(context, position, [
      if (item is _Custom)
        MenuItem.button(
          'Emoji info',
          icon: Icons.info_outline,
          onTap: () => showEmojiInfoSheet(
            context,
            customId: item.emoji['_id'] as String,
            emoji: item.emoji,
          ),
        ),
      MenuItem.button(
        favourite ? 'Unfavourite emoji' : 'Favourite emoji',
        icon: favourite ? Icons.star : Icons.star_outline,
        onTap: () => settings.toggleFavouriteEmoji(id),
      ),
    ]);
  }

  void _jumpToSection(String key) {
    if (_filter.text.isNotEmpty) {
      _filter.clear();
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _sectionKeys[key]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final settings = context.watch<SettingsStore>();
    final cs = context.cs;
    final d = data;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final q = _filter.text.trim().toLowerCase();
    final favouriteIds = settings.favouriteEmojiIds;
    final topIds = settings.topEmojiIds();
    _fetchMissingCustomEmojis(store, [...favouriteIds, ...topIds]);

    final servers = store.serverList
        .where((s) => _emojisOf(store, s['_id'] as String).isNotEmpty)
        .toList();
    final currentServer = widget.serverId;
    if (currentServer != null) {
      final current = servers.indexWhere((s) => s['_id'] == currentServer);
      if (current > 0) servers.insert(0, servers.removeAt(current));
    }

    final favouriteItems = _itemsForIds(store, d, favouriteIds);
    final topItems = _itemsForIds(store, d, topIds);
    final searchItems = q.isEmpty
        ? const <_Item>[]
        : <_Item>[
            for (final s in servers)
              for (final e in _emojisOf(store, s['_id'] as String))
                if ((e['name'] as String? ?? '').toLowerCase().contains(q))
                  _Custom(e),
            for (final e in d.dedupe)
              if (e.shorthands.any((s) => s.toLowerCase().contains(q)))
                _Unicode(e.shorthands.first, e.emoji),
          ];

    Widget cell(_Item it) {
      Widget child;
      String? pick;
      if (it is _Custom) {
        child = NetImage(
          '$customEmojiBaseUrl/${it.emoji['_id']}',
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
        pick = ':${it.emoji['_id']}:';
      } else if (it is _Unicode) {
        child = EmojiView(it.text, size: 32);
        pick = it.text;
      } else {
        return const SizedBox.shrink();
      }
      final id = _emojiIdOf(it);
      return GestureDetector(
        onSecondaryTapUp: (d) => _menu(context, settings, it, d.globalPosition),
        onLongPressStart: (d) => _menu(context, settings, it, d.globalPosition),
        child: MouseRegion(
          onEnter: (_) => setState(() => hovered = it),
          child: InkWell(
            borderRadius: br(Radius_.sm),
            onTap: () {
              if (HardwareKeyboard.instance.isAltPressed) {
                _toggle(settings, it);
                return;
              }
              widget.onText(pick!);
              _recordUse(settings, id);
            },
            child: Padding(padding: const EdgeInsets.all(Gap.sm), child: child),
          ),
        ),
      );
    }

    final slivers = <Widget>[];
    void grid(List<_Item> items) {
      slivers.add(
        SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 40,
            mainAxisExtent: 40,
          ),
          delegate: SliverChildBuilderDelegate(
            (c, i) => cell(items[i]),
            childCount: items.length,
          ),
        ),
      );
    }

    void title(String key, String text, {IconData? icon, bool fill = false}) {
      final sectionKey = _sectionKeys[key] ??= GlobalKey();
      slivers.add(
        SliverToBoxAdapter(
          child: Container(
            key: sectionKey,
            height: 40,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: Gap.md),
            child: Row(
              spacing: 8,
              children: [
                if (icon != null)
                  Icon(
                    icon,
                    size: 20,
                    fill: fill ? 1 : 0,
                    color: cs.onSurfaceVariant,
                  ),
                Flexible(child: Text(tr(text))),
              ],
            ),
          ),
        ),
      );
    }

    if (q.isNotEmpty) {
      grid(searchItems);
    } else {
      if (favouriteItems.isNotEmpty) {
        title('favourites', 'Favourites', icon: Icons.star, fill: true);
        grid(favouriteItems);
      }
      if (topItems.isNotEmpty) {
        title('top', 'Frequently Used', icon: Icons.history);
        grid(topItems);
      }
      for (final s in servers) {
        final id = s['_id'] as String;
        final key = 'server:$id';
        final sectionKey = _sectionKeys[key] ??= GlobalKey();
        slivers.add(
          SliverToBoxAdapter(
            child: Container(
              key: sectionKey,
              height: 40,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: Gap.md),
              child: Row(
                spacing: 8,
                children: [
                  IconAvatar(
                    url: store.api.fileUrl(
                      'icons',
                      s['icon'] as Map?,
                      width: 48,
                    ),
                    name: s['name'] as String? ?? '?',
                    size: 24,
                    square: false,
                  ),
                  Flexible(
                    child: Text(
                      s['name'] as String? ?? '',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        grid([for (final e in _emojisOf(store, id)) _Custom(e)]);
      }
      title('default', 'Default');
      grid([for (final e in d.all) _Unicode(e.shorthands.first, e.emoji)]);
    }

    String? previewName;
    Widget? previewGraphic;
    String? previewFrom;
    bool previewFavourite = false;
    final h = hovered;
    if (h is _Custom) {
      previewName = ':${h.emoji['name']}:';
      previewGraphic = NetImage(
        '$customEmojiBaseUrl/${h.emoji['_id']}',
        width: 24,
        height: 24,
      );
      previewFrom =
          store.servers[(h.emoji['parent'] as Map?)?['id']]?['name']
              as String? ??
          'Unknown Server';
      previewFavourite = settings.isFavouriteEmoji(h.emoji['_id'] as String);
    } else if (h is _Unicode) {
      previewName = ':${h.name}:';
      previewGraphic = EmojiView(h.text, size: 24);
      previewFavourite = settings.isFavouriteEmoji(h.name);
    }
    if (hovered == null) {
      final first = q.isNotEmpty
          ? searchItems.firstOrNull
          : (favouriteItems.isNotEmpty
                ? favouriteItems.first
                : topItems.isNotEmpty
                ? topItems.first
                : null);
      if (first != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && hovered == null) setState(() => hovered = first);
        });
      }
    }
    // keep the unused settings subscription so pack changes rebuild the grid
    settings.unicodeEmoji;

    Widget railButton(String key, Widget child) => InkWell(
      onTap: () => _jumpToSection(key),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: SizedBox(width: 32, height: 32, child: Center(child: child)),
      ),
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: TextField(
            controller: _filter,
            autofocus:
                screenClassOf(MediaQuery.sizeOf(context)) != ScreenClass.phone,
            decoration: InputDecoration(
              hintText: 'Search for emojis...',
              isDense: true,
              border: OutlineInputBorder(borderRadius: br(Radius_.xl)),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: Gap.md),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: ListView(
                  children: [
                    if (favouriteItems.isNotEmpty)
                      railButton(
                        'favourites',
                        Icon(
                          Icons.star,
                          size: 26,
                          fill: 1,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    if (topItems.isNotEmpty)
                      railButton(
                        'top',
                        Icon(
                          Icons.history,
                          size: 26,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    for (final s in servers)
                      railButton(
                        'server:${s['_id']}',
                        IconAvatar(
                          url: store.api.fileUrl(
                            'icons',
                            s['icon'] as Map?,
                            width: 64,
                          ),
                          name: s['name'] as String? ?? '?',
                          size: 32,
                          square: false,
                        ),
                      ),
                    railButton(
                      'default',
                      Icon(
                        Icons.mood,
                        size: 26,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: CustomScrollView(
                        controller: _scroll,
                        slivers: slivers,
                      ),
                    ),
                    SizedBox(
                      height: 40,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Gap.md),
                        child: previewName == null
                            ? null
                            : Row(
                                spacing: 8,
                                children: [
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: previewGraphic,
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          spacing: 4,
                                          children: [
                                            if (previewFavourite)
                                              const Icon(Icons.star, size: 14),
                                            Flexible(
                                              child: Text(
                                                previewName,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (previewFrom != null)
                                          Text.rich(
                                            TextSpan(
                                              text: 'from ',
                                              children: [
                                                TextSpan(
                                                  text: previewFrom,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: cs.onSurfaceVariant,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ----- gifs -----

enum _Provider { gifbox, klipy }

enum _GifPreviewType { video, image }

class _PreviewMedia {
  const _PreviewMedia(
    this.type,
    this.url, {
    this.poster,
    this.width = 0,
    this.height = 0,
  });
  final _GifPreviewType type;
  final String url;
  final String? poster;
  final double width, height;
}

class _PickerGif {
  const _PickerGif({
    required this.url,
    required this.preview,
    required this.source,
    this.id,
    this.title,
    this.poster,
  });
  final String url;
  final String? id, title, poster;
  final _PreviewMedia preview;
  final _Provider source;

  String get key => '${source.name}:${id ?? url}';

  double get aspectRatio {
    var w = preview.width, h = preview.height;
    if (w <= 0 || h <= 0) return 1;
    h = math.min(h, w * _maxTileHeightRatio);
    return w / h;
  }
}

class _GifboxMedia {
  _GifboxMedia(this.url, this.width, this.height);
  final String url;
  final double width, height;
}

class _GifboxGif {
  _GifboxGif({
    required this.id,
    required this.title,
    required this.url,
    required this.media,
  });
  final String id, title, url;
  final Map<String, _GifboxMedia> media;
}

class _GifboxPage {
  _GifboxPage(this.results, this.nextCursor);
  final List<_GifboxGif> results;
  final String? nextCursor;
}

class _CategoryTileData {
  _CategoryTileData({required this.title, required this.query, this.preview});
  final String title, query;
  final _PreviewMedia? preview;
}

class _GifboxCategories {
  _GifboxCategories(this.categories, this.featured);
  final List<_CategoryTileData> categories;
  final _PreviewMedia? featured;
}

Map<String, _GifboxMedia> _gifboxMediaMap(Object? value) {
  final out = <String, _GifboxMedia>{};
  if (value is! Map) return out;
  for (final entry in value.entries) {
    final key = entry.key;
    final media = entry.value;
    if (key is! String || media is! Map || media['url'] is! String) continue;
    out[key] = _GifboxMedia(
      media['url'] as String,
      (media['width'] as num?)?.toDouble() ?? 0,
      (media['height'] as num?)?.toDouble() ?? 0,
    );
  }
  return out;
}

_GifboxApi? _gifboxApi(BuildContext context) {
  final store = context.read<ClientStore>();
  final services = store.api.config?.services ?? const {};
  final raw = services['gifbox'];
  String? origin;
  if (raw is String) {
    origin = raw;
  } else if (raw is Map) {
    if (raw['enabled'] == false) return null;
    origin = raw['url'] as String?;
  }
  if (origin == null || origin.isEmpty) return null;
  return _GifboxApi(origin, store.api.token);
}

/// Picker API client for the instance-configured Gifbox service.
class _GifboxApi {
  _GifboxApi(String origin, this.sessionToken)
    : baseUrl =
          '${origin.replaceFirst(RegExp(r'/+$'), '')}'
          '${origin.replaceFirst(RegExp(r'/+$'), '').endsWith('/api/stoat/v1') ? '' : '/api/stoat/v1'}';

  final String baseUrl;
  final String? sessionToken;

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, String?> params = const {},
  }) async {
    final query = <String, String>{
      for (final entry in params.entries)
        if (entry.value != null) entry.key: entry.value!,
    };
    final uri = Uri.parse(
      '$baseUrl$path',
    ).replace(queryParameters: query.isEmpty ? null : query);
    final headers = {
      'Accept': 'application/json',
      if (sessionToken != null) 'X-Session-Token': sessionToken!,
    };
    final res = method == 'POST'
        ? await http.post(uri, headers: headers)
        : await http.get(uri, headers: headers);
    if (res.statusCode >= 400) {
      throw Exception('Gifbox request failed: ${res.statusCode}');
    }
    if (res.body.isEmpty) return null;
    return jsonDecode(res.body);
  }

  Future<_GifboxPage> search(String query, {String? cursor}) =>
      _page('/search', {
        'q': query.trim(),
        'limit': '$_gifPageSize',
        'cursor': cursor,
      });

  Future<_GifboxPage> featured({String? cursor}) =>
      _page('/featured', {'limit': '$_gifPageSize', 'cursor': cursor});

  Future<_GifboxPage> _page(
    String path,
    Map<String, String?> params,
  ) async {
    final body = await _request('GET', path, params: params);
    final results = (body is Map ? body['results'] : null) as List? ?? [];
    return _GifboxPage([
      for (final row in results)
        if (row is Map &&
            row['id'] is String &&
            row['url'] is String &&
            row['media'] is Map)
          _GifboxGif(
            id: row['id'] as String,
            title: row['title'] as String? ?? '',
            url: row['url'] as String,
            media: _gifboxMediaMap(row['media']),
          ),
    ], body is Map ? (body['nextCursor'] ?? body['next_cursor']) as String? : null);
  }

  Future<_GifboxCategories> categories() async {
    final body = await _request('GET', '/categories');
    final categories = (body is Map ? body['categories'] : null) as List? ?? [];
    final featured = (body is Map ? body['featured'] : null) as Map?;
    return _GifboxCategories([
      for (final row in categories)
        if (row is Map)
          _CategoryTileData(
            title: row['name'] as String? ?? row['title'] as String? ?? '',
            query: row['query'] as String? ?? row['name'] as String? ?? '',
            preview: gifboxPreviewMedia(_gifboxMediaMap(row['preview'])),
          ),
    ], gifboxPreviewMedia(_gifboxMediaMap(featured?['preview'])));
  }

  Future<void> share(String id) => _request(
    'POST',
    '/gifs/${Uri.encodeComponent(id)}/share',
  ).then((_) {});
}

/// Pick the lightest animated preview, falling back to a GIF or still image.
_PreviewMedia? gifboxPreviewMedia(Map<String, _GifboxMedia> media) {
  for (final key in ['mp4', 'webm']) {
    final item = media[key];
    if (item != null) {
      return _PreviewMedia(
        _GifPreviewType.video,
        item.url,
        poster: gifboxPosterUrl(media),
        width: item.width,
        height: item.height,
      );
    }
  }
  for (final key in ['gif_low', 'gif_high', 'thumbnail', 'poster']) {
    final item = media[key];
    if (item != null) {
      return _PreviewMedia(
        _GifPreviewType.image,
        item.url,
        width: item.width,
        height: item.height,
      );
    }
  }
  return null;
}

String? gifboxPosterUrl(Map<String, _GifboxMedia> media) =>
    (media['poster'] ?? media['thumbnail'])?.url;

String? gifboxIdFromUrl(String? url) {
  final u = Uri.tryParse(url ?? '');
  if (u == null || u.scheme != 'https') return null;
  final match =
      RegExp(r'^/view/([^/]+)').firstMatch(u.path) ??
      RegExp(r'^/media/post/([^/]+)/').firstMatch(u.path);
  if (match == null) return null;
  String raw;
  try {
    raw = Uri.decodeComponent(match.group(1)!);
  } catch (_) {
    return null;
  }
  final id = raw.length > 21 ? raw.substring(0, 21) : raw;
  return id.length == 21 && RegExp(r'^[\w-]+$').hasMatch(id) ? id : null;
}

class _ResultPage {
  _ResultPage(this.items, this.nextCursor, this.hasMore);
  final List<_PickerGif> items;
  final String? nextCursor;
  final bool hasMore;
}

class _GifPicker extends StatefulWidget {
  const _GifPicker({required this.onMessage});
  final void Function(String) onMessage;
  @override
  State<_GifPicker> createState() => _GifPickerState();
}

class _GifPickerState extends State<_GifPicker> {
  final _filter = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  String query = '';
  bool showFavourites = false;
  _Provider provider = _Provider.gifbox;

  bool _started = false;
  bool _categoriesLoading = false;
  Object? _categoriesError;
  int _categoriesGeneration = 0;
  List<_CategoryTileData> _categories = [];
  _PreviewMedia? _featuredPreview;

  final List<_PickerGif> _gifs = [];
  bool _fetching = false;
  bool _hasMore = true;
  Object? _searchError;
  String? _nextCursor;
  int _klipyPage = 1;
  int _searchGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _loadCategories();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _setFilter(String v) {
    _filter.value = TextEditingValue(
      text: v,
      selection: TextSelection.collapsed(offset: v.length),
    );
    _debounce?.cancel();
    _applyQuery(v.trim().toLowerCase());
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      _applyQuery(v.trim().toLowerCase());
    });
    setState(() {});
  }

  void _applyQuery(String q) {
    if (!mounted) return;
    final changed = q != query || showFavourites;
    if (!changed) return;
    setState(() {
      query = q;
      showFavourites = false;
    });
    if (q.isNotEmpty) {
      _startSearch();
    } else {
      setState(() {
        _gifs.clear();
        _searchError = null;
        _hasMore = true;
        _nextCursor = null;
      });
    }
  }

  void _startSearch() {
    _searchGeneration++;
    _fetching = false;
    setState(() {
      _gifs.clear();
      _searchError = null;
      _hasMore = true;
      _nextCursor = null;
      _klipyPage = 1;
    });
    _fetchMore();
  }

  Future<void> _loadCategories() async {
    final p = provider;
    final generation = ++_categoriesGeneration;
    if (mounted) {
      setState(() {
        _categoriesLoading = true;
        _categoriesError = null;
      });
    }
    try {
      final categories = p == _Provider.gifbox
          ? await _loadGifboxCategories()
          : await _loadKlipyCategories();
      if (!mounted || generation != _categoriesGeneration || p != provider) {
        return;
      }
      setState(() {
        _categories = categories.categories;
        _featuredPreview = categories.featured;
        _categoriesLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _categoriesGeneration || p != provider) {
        return;
      }
      setState(() {
        _categories = [];
        _featuredPreview = null;
        _categoriesError = e;
        _categoriesLoading = false;
      });
    }
  }

  Future<_GifboxCategories> _loadGifboxCategories() async {
    final api = _gifboxApi(context);
    if (api == null) throw Exception('Gifbox is not configured');
    return api.categories();
  }

  Future<_GifboxCategories> _loadKlipyCategories() async {
    if (_klipyKey.isEmpty) return _GifboxCategories([], null);
    final r = await http.get(
      Uri.parse(
        '$klipyApiBaseUrl/${Uri.encodeComponent(_klipyKey)}/gifs/categories?locale=en_US',
      ),
    );
    if (r.statusCode >= 400) {
      throw Exception('KLIPY categories failed: ${r.statusCode}');
    }
    final cats = (jsonDecode(r.body)['data']['categories'] as List);
    return _GifboxCategories([
      for (final c in cats)
        _CategoryTileData(
          title: c['category'] as String,
          query: c['query'] as String,
          preview: _PreviewMedia(
            _GifPreviewType.image,
            c['preview_url'] as String,
          ),
        ),
    ], null);
  }

  Future<_ResultPage> _fetchPage() async {
    if (provider == _Provider.gifbox) {
      final api = _gifboxApi(context);
      if (api == null) throw Exception('Gifbox is not configured');
      final page = query == _featuredFilter
          ? await api.featured(cursor: _nextCursor)
          : await api.search(query, cursor: _nextCursor);
      return _ResultPage([
        for (final gif in page.results)
          if (gifboxPreviewMedia(gif.media) case final preview?)
            _PickerGif(
              url: gif.url,
              id: gif.id,
              title: gif.title,
              poster: gifboxPosterUrl(gif.media),
              preview: preview,
              source: _Provider.gifbox,
            ),
      ], page.nextCursor, page.nextCursor != null);
    }

    if (_klipyKey.isEmpty) return _ResultPage([], null, false);
    final params = {
      'page': '$_klipyPage',
      'per_page': '$_gifPageSize',
      'locale': 'us',
      'format_filter': 'webm',
      'content_filter': 'high',
      if (query != _featuredFilter) 'q': query,
    };
    final endpoint = query == _featuredFilter ? 'trending' : 'search';
    final r = await http.get(
      Uri.parse(
        '$klipyApiBaseUrl/${Uri.encodeComponent(_klipyKey)}/gifs/$endpoint',
      ).replace(queryParameters: params),
    );
    if (r.statusCode >= 400) {
      throw Exception('KLIPY search failed: ${r.statusCode}');
    }
    final body = jsonDecode(r.body);
    if (body['result'] != true) throw Exception('KLIPY search failed');
    final out = <_PickerGif>[];
    for (final g in (body['data']['data'] as List)) {
      final f = g['file'] as Map?;
      final media = f?['sm']?['webm'] ?? f?['md']?['webm'] ?? f?['hd']?['webm'];
      final url = media?['url'] as String?;
      if (url == null) continue;
      final slug = g['slug'] as String?;
      out.add(
        _PickerGif(
          url: slug != null ? '$klipyUrl/gifs/${Uri.encodeComponent(slug)}' : url,
          id: slug,
          title: g['title'] as String?,
          preview: _PreviewMedia(
            _GifPreviewType.video,
            url,
            width: (media?['width'] as num?)?.toDouble() ?? 0,
            height: (media?['height'] as num?)?.toDouble() ?? 0,
          ),
          source: _Provider.klipy,
        ),
      );
    }
    return _ResultPage(out, null, out.length >= _gifPageSize);
  }

  Future<void> _fetchMore() async {
    if (_fetching || !_hasMore || query.isEmpty || showFavourites) return;
    final generation = _searchGeneration;
    _fetching = true;
    if (mounted) setState(() {});
    try {
      final page = await _fetchPage();
      if (!mounted || generation != _searchGeneration) return;
      final seen = _gifs.map((g) => g.key).toSet();
      setState(() {
        _gifs.addAll([
          for (final gif in page.items)
            if (seen.add(gif.key)) gif,
        ]);
        _nextCursor = page.nextCursor;
        _hasMore = page.hasMore;
        if (provider == _Provider.klipy) _klipyPage++;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMoreIfNeeded());
    } catch (e) {
      if (mounted && generation == _searchGeneration) {
        setState(() => _searchError = e);
      }
    } finally {
      if (generation == _searchGeneration) {
        _fetching = false;
        if (mounted) setState(() {});
      }
    }
  }

  void _loadMoreIfNeeded() {
    if (!mounted || !_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 350) _fetchMore();
  }

  void _toggleFavourite(_PickerGif gif) {
    context.read<SettingsStore>().toggleFavouriteGif(
      url: gif.url,
      name: gif.title ?? gif.url,
      preview: gif.preview.url,
      image: gif.preview.type == _GifPreviewType.image,
      width: gif.preview.width > 0 ? gif.preview.width : null,
      height: gif.preview.height > 0 ? gif.preview.height : null,
      gifboxId: gif.id ?? gifboxIdFromUrl(gif.url),
    );
  }

  void _sendGif(_PickerGif gif) {
    Future<void>? share;
    if (gif.source == _Provider.gifbox && gif.id != null) {
      share = _gifboxApi(context)?.share(gif.id!);
    } else if (gif.source == _Provider.klipy && gif.id != null) {
      share = _shareKlipy(gif.id!);
    }
    widget.onMessage(gif.url);
    if (share != null) unawaited(share.catchError((_) {}));
  }

  Future<void> _shareKlipy(String slug) async {
    await http.post(
      Uri.parse(
        '$klipyApiBaseUrl/${Uri.encodeComponent(_klipyKey)}/gifs/share/${Uri.encodeComponent(slug)}',
      ),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'q': query == _featuredFilter ? '' : query}),
    );
  }

  void _gifMenu(_PickerGif gif, Offset position) {
    final settings = context.read<SettingsStore>();
    final favourite = settings.isFavouriteGif(gif.url);
    final gifbox = gif.source == _Provider.gifbox;
    showContextMenu(context, position, [
      MenuItem.button(
        favourite ? 'Unfavourite GIF' : 'Favourite GIF',
        icon: favourite ? Icons.star : Icons.star_outline,
        onTap: () => _toggleFavourite(gif),
      ),
      MenuItem.button(
        gifbox ? 'Open in Gifbox' : 'Open GIF',
        icon: Icons.open_in_new,
        onTap: () => openUrl(gif.url),
      ),
      MenuItem.button(
        'Copy link to GIF',
        icon: Icons.link,
        onTap: () => Clipboard.setData(ClipboardData(text: gif.url)),
      ),
    ]);
  }

  Widget _media(_PreviewMedia preview, {bool autoplay = true}) =>
      preview.type == _GifPreviewType.video
      ? MediaVideo(
          url: preview.url,
          controls: false,
          loop: true,
          muted: true,
          autoplay: autoplay,
          fit: BoxFit.cover,
        )
      : NetImage(
          preview.url,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );

  Widget _categoryTile({
    required String title,
    required VoidCallback onTap,
    _PreviewMedia? preview,
    bool gradient = false,
  }) {
    final cs = context.cs;
    return Material(
      color: cs.surfaceContainerHighest,
      borderRadius: br(Radius_.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (gradient && preview == null)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [cs.primary, cs.tertiary],
                  ),
                ),
              ),
            if (preview != null)
              _ViewportMedia(
                poster: preview.poster,
                child: _media(preview),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0xB3000000)],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Gap.md),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Text(
                  tr(title),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categoriesBody(SettingsStore settings) {
    if (_categoriesLoading && _categories.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_categoriesError != null && _categories.isEmpty) {
      return _Centered(
        title: tr('Could not load GIF categories'),
        body: '${_categoriesError is Exception ? _categoriesError.toString() : tr('Unknown error')}',
        action: FilledButton(
          onPressed: _loadCategories,
          child: Text(tr('Retry')),
        ),
      );
    }
    final favourites = settings.favouriteGifs;
    final recent = settings.mostRecentFavouriteGif;
    final tiles = <Widget>[
      if (favourites.isNotEmpty)
        _categoryTile(
          title: 'Favourites',
          preview: recent == null
              ? null
              : _PreviewMedia(
                  recent['image'] == true
                      ? _GifPreviewType.image
                      : _GifPreviewType.video,
                  recent['preview'] as String,
                ),
          onTap: () => setState(() => showFavourites = true),
        ),
      _categoryTile(
        title: 'Trending GIFs',
        preview: _featuredPreview,
        gradient: true,
        onTap: () => _setFilter(_featuredFilter),
      ),
      for (final cat in _categories)
        _categoryTile(
          title: cat.title,
          preview: cat.preview,
          onTap: () => _setFilter(cat.query),
        ),
    ];
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: Gap.md),
      children: [
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 2,
          mainAxisSpacing: Gap.sm,
          crossAxisSpacing: Gap.sm,
          childAspectRatio: 16 / 10,
          padding: const EdgeInsets.symmetric(vertical: Gap.sm),
          children: tiles,
        ),
        if (provider == _Provider.klipy) const _KlipyCredit(),
      ],
    );
  }

  List<_PickerGif> _favouriteGifs(SettingsStore settings) => [
    for (final gif in settings.favouriteGifs)
      _PickerGif(
        url: gif['url'] as String,
        id: gif['id'] as String? ?? gifboxIdFromUrl(gif['url'] as String),
        title: gif['name'] as String?,
        preview: _PreviewMedia(
          gif['image'] == true ? _GifPreviewType.image : _GifPreviewType.video,
          gif['preview'] as String,
          width: (gif['width'] as num?)?.toDouble() ?? 0,
          height: (gif['height'] as num?)?.toDouble() ?? 0,
        ),
        source: gifboxIdFromUrl(gif['url'] as String) == null
            ? _Provider.klipy
            : _Provider.gifbox,
      ),
  ];

  Widget _resultsBody(SettingsStore settings, List<_PickerGif> data) {
    final cs = context.cs;
    final searching = !showFavourites;
    if (searching && _fetching && data.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (searching && _searchError != null && data.isEmpty) {
      return _Centered(
        title: tr('Could not load GIFs'),
        body: '$_searchError',
        action: FilledButton(
          onPressed: _fetchMore,
          child: Text(tr('Retry')),
        ),
      );
    }
    if (data.isEmpty) {
      return provider == _Provider.klipy && searching
          ? _Centered(title: tr('No GIFs found'), body: null, credit: true)
          : showFavourites
          ? _Centered(
              title: tr('No favourite GIFs yet'),
              body: tr('Click the star on GIFs to stash them here.'),
            )
          : _Centered(
              title: tr('No GIFs found'),
              body: tr(
                "Can't find the perfect GIF? Head to Gifbox and upload your own for everyone to use.",
              ),
              action: FilledButton(
                onPressed: () => openUrl(gifboxUploadUrl),
                child: Text(tr('Upload to Gifbox')),
              ),
            );
    }
    return CustomScrollView(
      controller: _scroll,
      scrollCacheExtent: ScrollCacheExtent.pixels(120),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.md,
            vertical: Gap.sm,
          ),
          sliver: SliverMasonryGrid.count(
            crossAxisCount: 2,
            mainAxisSpacing: Gap.sm,
            crossAxisSpacing: Gap.sm,
            childCount: data.length,
            itemBuilder: (c, i) {
              final gif = data[i];
              return _GifTile(
                key: ValueKey(gif.key),
                gif: gif,
                favourite: settings.isFavouriteGif(gif.url),
                onSend: () => _sendGif(gif),
                onToggleFavourite: () => _toggleFavourite(gif),
                onMenu: (position) => _gifMenu(gif, position),
              );
            },
          ),
        ),
        SliverToBoxAdapter(
          child: Column(
            children: [
              if (_fetching && data.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: Gap.md),
                  child: CircularProgressIndicator(),
                ),
              if (_searchError != null && data.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.sm),
                  child: TextButton(
                    onPressed: _fetchMore,
                    child: Text(tr('Failed to load more GIFs. Retry')),
                  ),
                ),
              provider == _Provider.klipy && searching
                  ? const _KlipyCredit()
                  : Padding(
                      padding: const EdgeInsets.symmetric(vertical: Gap.l),
                      child: Column(
                        children: [
                          Text(
                            tr(
                              showFavourites
                                  ? 'Click the star on GIFs to stash them here.'
                                  : 'Got a better GIF? Share it with everyone on Gifbox.',
                            ),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          if (!showFavourites)
                            TextButton(
                              onPressed: () => openUrl(gifboxUploadUrl),
                              child: Text(tr('Upload to Gifbox')),
                            ),
                        ],
                      ),
                    ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final settings = context.watch<SettingsStore>();
    final dismissed = settings.sectionState(_gifboxDismissKey, false);
    final data = showFavourites ? _favouriteGifs(settings) : _gifs;

    Widget body = query.isEmpty && !showFavourites
        ? _categoriesBody(settings)
        : _resultsBody(settings, data);

    return Column(
      children: [
        if (provider == _Provider.gifbox && !dismissed)
          Container(
            margin: const EdgeInsets.fromLTRB(Gap.md, 0, Gap.md, Gap.md),
            padding: const EdgeInsets.all(Gap.l),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              borderRadius: br(Radius_.md),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'GIFs are now powered by Gifbox and Klipy',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  'Gifbox is provided by StoatChat (Revolt Platforms Ltd). Klipy is provided by Kikliko Inc. Both services are free to use and allow you to upload your own GIFs for everyone to use.',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => openUrl(gifboxInfoUrl),
                      child: Text(tr('Learn more')),
                    ),
                    FilledButton(
                      onPressed: () =>
                          settings.setSectionState(_gifboxDismissKey, true),
                      child: Text(tr('Got it')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: Row(
            spacing: 8,
            children: [
              for (final p in _Provider.values)
                Expanded(
                  child: p == provider
                      ? FilledButton(
                          onPressed: () {},
                          child: Text(
                            p == _Provider.gifbox ? 'Gifbox' : 'KLIPY',
                          ),
                        )
                      : OutlinedButton(
                          onPressed: () {
                            if (p == provider) return;
                            setState(() {
                              provider = p;
                              _categories = [];
                              _featuredPreview = null;
                            });
                            _loadCategories();
                            if (query.isNotEmpty) _startSearch();
                          },
                          child: Text(
                            p == _Provider.gifbox ? 'Gifbox' : 'KLIPY',
                          ),
                        ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Gap.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.md),
          child: Row(
            children: [
              if (_filter.text.isNotEmpty || showFavourites)
                IconButton(
                  tooltip: 'Back to categories',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => _setFilter(''),
                ),
              Expanded(
                child: showFavourites
                    ? SizedBox(
                        height: 40,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            tr('Favourites'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      )
                    : TextField(
                        controller: _filter,
                        autofocus:
                            screenClassOf(MediaQuery.sizeOf(context)) !=
                            ScreenClass.phone,
                        decoration: InputDecoration(
                          hintText: provider == _Provider.klipy
                              ? 'Search KLIPY'
                              : 'Search for GIFs...',
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: br(Radius_.xl),
                          ),
                        ),
                        onChanged: _onChanged,
                      ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Gap.md),
        Expanded(child: body),
      ],
    );
  }
}

class _GifTile extends StatefulWidget {
  const _GifTile({
    super.key,
    required this.gif,
    required this.favourite,
    required this.onSend,
    required this.onToggleFavourite,
    required this.onMenu,
  });
  final _PickerGif gif;
  final bool favourite;
  final VoidCallback onSend, onToggleFavourite;
  final void Function(Offset) onMenu;

  @override
  State<_GifTile> createState() => _GifTileState();
}

class _GifTileState extends State<_GifTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final phone = screenClassOf(MediaQuery.sizeOf(context)) == ScreenClass.phone;
    final showStar = phone || _hovered || _focused || widget.favourite;
    final preview = widget.gif.preview;
    return AspectRatio(
      aspectRatio: widget.gif.aspectRatio,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
        onLongPressStart: (d) => widget.onMenu(d.globalPosition),
        child: Material(
          color: cs.surfaceContainerHighest,
          borderRadius: br(Radius_.md),
          clipBehavior: Clip.antiAlias,
          child: FocusableActionDetector(
            onFocusChange: (v) => setState(() => _focused = v),
            child: InkWell(
              onTap: widget.onSend,
              onHover: (v) => setState(() => _hovered = v),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _ViewportMedia(
                    poster: widget.gif.poster ?? preview.poster,
                    child: preview.type == _GifPreviewType.video
                        ? MediaVideo(
                            url: preview.url,
                            controls: false,
                            loop: true,
                            muted: true,
                            autoplay: true,
                            fit: BoxFit.cover,
                          )
                        : NetImage(
                            preview.url,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                  ),
                  Positioned(
                    top: 6,
                    left: 6,
                    child: AnimatedOpacity(
                      opacity: showStar ? 1 : 0,
                      duration: const Duration(milliseconds: 120),
                      child: IgnorePointer(
                        ignoring: !showStar,
                        child: Material(
                          color: cs.surfaceContainerHigh.withValues(alpha: .92),
                          borderRadius: br(Radius_.sm),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: widget.onToggleFavourite,
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: Icon(
                                widget.favourite ? Icons.star : Icons.star_outline,
                                size: 18,
                                color: widget.favourite
                                    ? cs.primary
                                    : cs.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps expensive animated media out of the tree until its tile approaches
/// the visible part of the picker. Removing [child] disposes media_kit players
/// instead of letting off-screen GIFs decode in the background.
class _ViewportMedia extends StatefulWidget {
  const _ViewportMedia({required this.child, this.poster});
  final Widget child;
  final String? poster;

  @override
  State<_ViewportMedia> createState() => _ViewportMediaState();
}

class _ViewportMediaState extends State<_ViewportMedia> {
  static const _margin = 400.0;
  ScrollPosition? _position;
  bool _visible = false;
  bool _queued = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_scheduleUpdate);
      _position = position;
      _position?.addListener(_scheduleUpdate);
    }
    _scheduleUpdate();
  }

  @override
  void dispose() {
    _position?.removeListener(_scheduleUpdate);
    super.dispose();
  }

  void _scheduleUpdate() {
    if (_queued || !mounted) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _updateVisibility();
    });
  }

  void _updateVisibility() {
    final object = context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) return;
    final viewport = RenderAbstractViewport.maybeOf(object);
    final viewportBox = viewport is RenderBox ? viewport as RenderBox : null;
    var visible = true;
    if (viewportBox != null && viewportBox.attached && viewportBox.hasSize) {
      final tileTop = object.localToGlobal(Offset.zero);
      final viewTop = viewportBox.localToGlobal(Offset.zero);
      final tile = tileTop & object.size;
      final view = Rect.fromLTRB(
        viewTop.dx,
        viewTop.dy - _margin,
        viewTop.dx + viewportBox.size.width,
        viewTop.dy + viewportBox.size.height + _margin,
      );
      visible = tile.overlaps(view);
    }
    if (visible != _visible) setState(() => _visible = visible);
  }

  @override
  Widget build(BuildContext context) {
    if (_visible) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (widget.poster != null)
            NetImage(
              widget.poster!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          widget.child,
        ],
      );
    }
    if (widget.poster != null) {
      return NetImage(
        widget.poster!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return const SizedBox.expand();
  }
}

class _Centered extends StatelessWidget {
  const _Centered({
    required this.title,
    required this.body,
    this.action,
    this.credit = false,
  });
  final String title;
  final String? body;
  final Widget? action;
  final bool credit;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(Gap.x),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
          ),
          if (body != null)
            Text(
              body!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ?action,
          if (credit) const _KlipyCredit(),
        ],
      ),
    ),
  );
}

class _KlipyCredit extends StatelessWidget {
  const _KlipyCredit();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: Gap.sm),
    child: Center(
      child: InkWell(
        onTap: () => openUrl(klipyUrl),
        child: Text(
          'Powered by KLIPY',
          style: TextStyle(
            fontSize: 12,
            decoration: TextDecoration.underline,
            color: context.cs.onSurfaceVariant,
          ),
        ),
      ),
    ),
  );
}
