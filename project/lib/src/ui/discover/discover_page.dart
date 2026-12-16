import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../core/links.dart';
import '../../router.dart';
import '../../theme/tokens.dart';
import '../interface/home_page.dart' show PageHeader;
import '../interface/redirects.dart';
import '../net_image.dart';
import '../widgets.dart';
import 'discover_directory.dart';

/// Native Discover directory. The directory catalogue itself is deliberately
/// external to the DawnChat API (the web client iframe bridged to the same
/// service); joining/adding still goes through the authenticated Go API.
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({super.key, required this.path});
  final String path;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  final _search = TextEditingController();
  final _pages = <DiscoverKind, DiscoverDirectoryPage>{};
  final _errors = <DiscoverKind, Object>{};
  final _loading = <DiscoverKind, bool>{};
  String? _tag;
  late DiscoverKind _kind;

  @override
  void initState() {
    super.initState();
    _kind = relPath(widget.path).startsWith('/discover/bots')
        ? DiscoverKind.bots
        : DiscoverKind.servers;
    _search.addListener(() => setState(() {}));
    _load(_kind);
  }

  @override
  void didUpdateWidget(DiscoverPage old) {
    super.didUpdateWidget(old);
    if (old.path == widget.path) return;
    final next = relPath(widget.path).startsWith('/discover/bots')
        ? DiscoverKind.bots
        : DiscoverKind.servers;
    if (next != _kind) {
      _kind = next;
      _tag = null;
      _load(next);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load(DiscoverKind kind, {bool force = false}) async {
    if (!force && (_pages.containsKey(kind) || _loading[kind] == true)) return;
    _loading[kind] = true;
    _errors.remove(kind);
    if (mounted) setState(() {});
    try {
      final page = await fetchDiscoverPage(discoverUrl, kind);
      if (!mounted) return;
      setState(() {
        _pages[kind] = page;
        _errors.remove(kind);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errors[kind] = e);
    } finally {
      _loading[kind] = false;
      if (mounted) setState(() {});
    }
  }

  void _switchKind(DiscoverKind kind) {
    if (kind == _kind) return;
    final path = kind == DiscoverKind.bots ? '/discover/bots' : '/discover';
    context.go(context.href(path));
  }

  Future<void> _openEntry(DiscoverEntry entry) async {
    if (!mounted) return;
    if (entry.kind == DiscoverKind.servers) {
      // Discoverable servers intentionally use their server id as a synthetic
      // invite target. Verified against GET/POST /invites/{target} in Go.
      await showInvitePrompt(context, entry.id);
    } else {
      // Verified against GET/POST /bots/{target}/invite in Go.
      await showBotPrompt(context, entry.id);
    }
  }

  String? _fileUrl(ClientStore store, Map<String, dynamic>? file, int width) {
    if (file == null) return null;
    return store.api.fileUrl(
      file['tag'] as String? ?? 'icons',
      file,
      width: width,
    );
  }

  List<DiscoverEntry> _filtered(DiscoverDirectoryPage page) {
    final q = _search.text.trim().toLowerCase();
    return [
      for (final entry in page.entries)
        if ((_tag == null || entry.tags.contains(_tag)) &&
            (q.isEmpty ||
                entry.name.toLowerCase().contains(q) ||
                entry.description.toLowerCase().contains(q) ||
                entry.tags.any((tag) => tag.toLowerCase().contains(q))))
          entry,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final page = _pages[_kind];
    final error = _errors[_kind];
    final loading = _loading[_kind] == true;
    final entries = page == null ? const <DiscoverEntry>[] : _filtered(page);
    final width = MediaQuery.sizeOf(context).width;
    final grid = width > 760;

    return Column(
      children: [
        PageHeader(
          icon: const Icon(Icons.explore),
          title: Text(tr('Discover')),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.md),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: tr('Search communities and bots'),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: Gap.md),
                  SegmentedButton<DiscoverKind>(
                    segments: [
                      ButtonSegment(
                        value: DiscoverKind.servers,
                        icon: const Icon(Icons.groups_outlined),
                        label: Text(tr('Servers')),
                      ),
                      ButtonSegment(
                        value: DiscoverKind.bots,
                        icon: const Icon(Icons.smart_toy_outlined),
                        label: Text(tr('Bots')),
                      ),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (selection) =>
                        _switchKind(selection.first),
                  ),
                ],
              ),
              if (page != null && page.popularTags.isNotEmpty) ...[
                const SizedBox(height: Gap.md),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final tag in page.popularTags)
                        FilterChip(
                          label: Text('#$tag'),
                          selected: _tag == tag,
                          onSelected: (selected) =>
                              setState(() => _tag = selected ? tag : null),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: loading && page == null
              ? const Center(child: CircularProgressIndicator())
              : error != null && page == null
              ? _DiscoverUnavailable(
                  error: error,
                  onRetry: () => _load(_kind, force: true),
                )
              : entries.isEmpty
              ? Center(
                  child: Text(
                    page == null
                        ? tr('Loading Discover…')
                        : tr('Nothing matches this search.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(_kind, force: true),
                  child: grid
                      ? GridView.builder(
                          padding: const EdgeInsets.all(Gap.l),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 390,
                                mainAxisExtent: 218,
                                crossAxisSpacing: Gap.l,
                                mainAxisSpacing: Gap.l,
                              ),
                          itemCount: entries.length,
                          itemBuilder: (c, i) => _DiscoverCard(
                            entry: entries[i],
                            iconUrl: _fileUrl(store, entries[i].icon, 256),
                            bannerUrl: _fileUrl(store, entries[i].banner, 768),
                            onTap: () => _openEntry(entries[i]),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(Gap.l),
                          itemCount: entries.length,
                          itemBuilder: (c, i) => Padding(
                            padding: const EdgeInsets.only(bottom: Gap.l),
                            child: _DiscoverCard(
                              entry: entries[i],
                              iconUrl: _fileUrl(store, entries[i].icon, 256),
                              bannerUrl: _fileUrl(
                                store,
                                entries[i].banner,
                                768,
                              ),
                              onTap: () => _openEntry(entries[i]),
                            ),
                          ),
                        ),
                ),
        ),
      ],
    );
  }
}

class _DiscoverUnavailable extends StatelessWidget {
  const _DiscoverUnavailable({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Wordmark(width: 220),
              const SizedBox(height: 16),
              Text(
                tr('Discover is unavailable right now'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr(
                  'The public directory is hosted by the external Discover service. Check back later or open it in your browser.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Text(
                errorText(error),
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.outline, fontSize: 12),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: Text(tr('Retry')),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => openUrl(discoverUrl),
                    icon: const Icon(Icons.open_in_new),
                    label: Text(tr('Open externally')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard({
    required this.entry,
    required this.iconUrl,
    required this.bannerUrl,
    required this.onTap,
  });

  final DiscoverEntry entry;
  final String? iconUrl;
  final String? bannerUrl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 66,
              width: double.infinity,
              child: bannerUrl == null
                  ? Container(color: cs.primaryContainer)
                  : NetImage(
                      bannerUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          Container(color: cs.primaryContainer),
                    ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.translate(
                      offset: const Offset(0, -20),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: br(16),
                          border: Border.all(color: cs.surface, width: 3),
                        ),
                        child: IconAvatar(
                          url: iconUrl,
                          name: entry.name,
                          size: 54,
                          forceCircle: true,
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: const Offset(0, -12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                              if (entry.featuredNew)
                                const Icon(Icons.fiber_new, size: 18),
                            ],
                          ),
                          Text(
                            entry.countLabel,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 45,
                            child: Text(
                              entry.description.trim(),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          if (entry.tags.isNotEmpty)
                            Text(
                              entry.tags
                                  .take(4)
                                  .map((tag) => '#$tag')
                                  .join(' '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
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
    );
  }
}
