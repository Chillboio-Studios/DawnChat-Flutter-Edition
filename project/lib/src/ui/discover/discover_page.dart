import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../router.dart';
import '../../theme/tokens.dart';
import '../interface/home_page.dart' show PageHeader;
import '../interface/redirects.dart';
import '../net_image.dart';
import '../widgets.dart';
import 'discover_directory.dart';

/// Native Discover directory backed by the active instance's first-party API;
/// joining/adding also goes through that instance's authenticated API.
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
  late final ClientStore _store;
  String? _tag;
  late DiscoverKind _kind;

  @override
  void initState() {
    super.initState();
    _store = context.read<ClientStore>();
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
      final page = await fetchDiscoverPage(_store.api, kind);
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
    final action = await showDialog<String>(
      context: context,
      builder: (_) => _DiscoverDetailsDialog(entry: entry),
    );
    // The bot flow must run from THIS context, not the dialog's: the dialog
    // unmounts when it closes, so anything it awaited post-pop silently died
    // on the context.mounted guard and the bot picker never appeared.
    if (action == 'add-bot' && mounted) {
      await showBotPrompt(context, entry.id);
    }
  }

  String? _fileUrl(Map<String, dynamic>? file) {
    final tag = file?['tag'] as String?;
    if (tag == null || tag.isEmpty) return null;
    return _store.api.fileUrl(tag, file);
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
              Wrap(
                spacing: Gap.md,
                runSpacing: Gap.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: SizedBox(
                      width: width > 560 ? 420 : double.infinity,
                      child: TextField(
                        controller: _search,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search, size: 20),
                          hintText: tr('Search communities and bots'),
                          isDense: true,
                          filled: true,
                          fillColor: cs.surfaceContainerHigh,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: br(28),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ),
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
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.explore_off_outlined,
                        size: 40,
                        color: cs.outline,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        page == null
                            ? tr('Loading Discover…')
                            : tr('Nothing matches this search.'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => _load(_kind, force: true),
                  child: grid
                      ? GridView.builder(
                          padding: const EdgeInsets.all(Gap.l),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 360,
                                mainAxisExtent: 258,
                                crossAxisSpacing: Gap.l,
                                mainAxisSpacing: Gap.l,
                              ),
                          itemCount: entries.length,
                          itemBuilder: (c, i) => _DiscoverCard(
                            entry: entries[i],
                            iconUrl: _fileUrl(entries[i].icon),
                            bannerUrl: _fileUrl(entries[i].banner),
                            onTap: () => _openEntry(entries[i]),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(Gap.l),
                          itemCount: entries.length,
                          itemBuilder: (c, i) => Padding(
                            padding: const EdgeInsets.only(bottom: Gap.l),
                            child: SizedBox(
                              height: 258,
                              child: _DiscoverCard(
                                entry: entries[i],
                                iconUrl: _fileUrl(entries[i].icon),
                                bannerUrl: _fileUrl(entries[i].banner),
                                onTap: () => _openEntry(entries[i]),
                              ),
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
                  'The directory could not be loaded from this DawnChat instance. Check your connection and try again.',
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
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(tr('Retry')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Deterministic two-stop gradient derived from the entry name, used as the
/// banner fallback so cardless entries still read as distinct communities
/// instead of a flat slab of container color.
LinearGradient _fallbackGradient(String name) {
  var hash = 0;
  for (final unit in name.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  final hue = (hash % 360).toDouble();
  final a = HSLColor.fromAHSL(1, hue, 0.45, 0.32).toColor();
  final b = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.5, 0.2).toColor();
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [a, b],
  );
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

  static const double _bannerHeight = 84;
  static const double _avatarSize = 64;

  ({String label, Color color})? _activity(BuildContext context) {
    final cs = context.cs;
    return switch (entry.activity) {
      'high' => (label: tr('Very active'), color: const Color(0xFF3BA55D)),
      'medium' => (label: tr('Active'), color: cs.tertiary),
      'low' => (label: tr('Quiet'), color: cs.outline),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final activity = _activity(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      elevation: 0,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: br(Radii.lg),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: .5)),
      ),
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: _bannerHeight,
                  width: double.infinity,
                  child: bannerUrl == null
                      ? Container(
                          decoration: BoxDecoration(
                            gradient: _fallbackGradient(entry.name),
                          ),
                        )
                      : NetImage(
                          bannerUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            decoration: BoxDecoration(
                              gradient: _fallbackGradient(entry.name),
                            ),
                          ),
                        ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 38, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (serverBadgeKind(entry.flags) != null) ...[
                              ServerBadge(flags: entry.flags, size: 17),
                              const SizedBox(width: 5),
                            ],
                            Expanded(
                              child: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16.5,
                                  letterSpacing: -0.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Icon(
                              entry.kind == DiscoverKind.servers
                                  ? Icons.groups_outlined
                                  : Icons.dns_outlined,
                              size: 14,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                entry.countLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            if (activity != null) ...[
                              const SizedBox(width: 10),
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: activity.color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                activity.label,
                                style: TextStyle(
                                  color: activity.color,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: Text(
                            entry.description.trim().isEmpty
                                ? tr('No description yet.')
                                : entry.description.trim(),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ),
                        if (entry.tags.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final tag in entry.tags.take(3))
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.secondaryContainer.withValues(
                                      alpha: .65,
                                    ),
                                    borderRadius: br(20),
                                  ),
                                  child: Text(
                                    '#$tag',
                                    style: TextStyle(
                                      color: cs.onSecondaryContainer,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Positioned(
              top: _bannerHeight - _avatarSize / 2,
              left: 16,
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.surfaceContainerLow, width: 4),
                ),
                child: IconAvatar(
                  url: iconUrl,
                  name: entry.name,
                  size: _avatarSize - 8,
                  forceCircle: true,
                ),
              ),
            ),
            if (entry.featuredNew)
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: cs.inverseSurface.withValues(alpha: .85),
                    borderRadius: br(20),
                  ),
                  child: Text(
                    tr('NEW'),
                    style: TextStyle(
                      color: cs.onInverseSurface,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Rich preview opened from a directory card: large banner, full description
/// and tags, with the join/add action inline — the details view itself is the
/// confirmation step, so joining happens directly rather than chaining into
/// the bare invite prompt.
class _DiscoverDetailsDialog extends StatefulWidget {
  const _DiscoverDetailsDialog({required this.entry});
  final DiscoverEntry entry;

  @override
  State<_DiscoverDetailsDialog> createState() =>
      _DiscoverDetailsDialogState();
}

class _DiscoverDetailsDialogState extends State<_DiscoverDetailsDialog> {
  bool _busy = false;

  String? _fileUrl(Map<String, dynamic>? file) {
    final tag = file?['tag'] as String?;
    if (tag == null || tag.isEmpty) return null;
    return context.read<ClientStore>().api.fileUrl(tag, file);
  }

  Future<void> _join() async {
    if (_busy) return;
    setState(() => _busy = true);
    final store = context.read<ClientStore>();
    final entry = widget.entry;
    try {
      if (entry.kind == DiscoverKind.bots) {
        // The bot flow needs the target-server picker, which is a real
        // second step rather than a redundant confirmation. It must run
        // from the page's context — this dialog is unmounting right now —
        // so hand control back with a result instead of running it here.
        Navigator.of(context).pop('add-bot');
        return;
      }
      // Discoverable servers intentionally use their server id as a
      // synthetic invite target. Verified against POST /invites/{target}.
      final res = await store.joinInvite(entry.id);
      if (!mounted) return;
      final server = res['server'] as Map?;
      if (server != null) {
        store.servers[server['_id']] = server.cast<String, dynamic>();
        for (final c in (res['channels'] as List? ?? [])) {
          store.channels[c['_id']] = (c as Map).cast<String, dynamic>();
        }
        Navigator.of(context).pop();
        context.goPath('/server/${server['_id']}');
      } else if (res['channel'] != null) {
        final ch = (res['channel'] as Map).cast<String, dynamic>();
        store.channels[ch['_id']] = ch;
        Navigator.of(context).pop();
        context.goPath('/channel/${ch['_id']}');
      } else {
        if (mounted) setState(() => _busy = false);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showSnack(context, errorText(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    final store = context.watch<ClientStore>();
    final entry = widget.entry;
    final bannerUrl = _fileUrl(entry.banner);
    final iconUrl = _fileUrl(entry.icon);
    final joined =
        entry.kind == DiscoverKind.servers &&
        store.servers.containsKey(entry.id);
    final activity = switch (entry.activity) {
      'high' => (tr('Very active'), const Color(0xFF3BA55D)),
      'medium' => (tr('Active'), cs.tertiary),
      'low' => (tr('Quiet'), cs.outline),
      _ => null,
    };

    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      shape: RoundedRectangleBorder(borderRadius: br(Radii.lg)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 470),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  SizedBox(
                    height: 150,
                    width: double.infinity,
                    child: bannerUrl == null
                        ? Container(
                            decoration: BoxDecoration(
                              gradient: _fallbackGradient(entry.name),
                            ),
                          )
                        : NetImage(
                            bannerUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              decoration: BoxDecoration(
                                gradient: _fallbackGradient(entry.name),
                              ),
                            ),
                          ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: IconButton.filledTonal(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  Positioned(
                    bottom: 12,
                    left: 20,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: cs.surface, width: 4),
                      ),
                      child: IconAvatar(
                        url: iconUrl,
                        name: entry.name,
                        size: 64,
                        forceCircle: true,
                      ),
                    ),
                  ),
                  if (entry.featuredNew)
                    Positioned(
                      top: 10,
                      left: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: cs.inverseSurface.withValues(alpha: .85),
                          borderRadius: br(20),
                        ),
                        child: Text(
                          tr('NEW'),
                          style: TextStyle(
                            color: cs.onInverseSurface,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (serverBadgeKind(entry.flags) != null) ...[
                          ServerBadge(flags: entry.flags, size: 20),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            entry.name,
                            style: const TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          entry.kind == DiscoverKind.servers
                              ? Icons.groups_outlined
                              : Icons.dns_outlined,
                          size: 15,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            entry.countLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (activity != null) ...[
                          const SizedBox(width: 12),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: activity.$2,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            activity.$1,
                            style: TextStyle(
                              color: activity.$2,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (entry.description.trim().isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        entry.description.trim(),
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                    ],
                    if (entry.tags.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in entry.tags)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: cs.secondaryContainer.withValues(
                                  alpha: .65,
                                ),
                                borderRadius: br(20),
                              ),
                              child: Text(
                                '#$tag',
                                style: TextStyle(
                                  color: cs.onSecondaryContainer,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: _busy
                            ? null
                            : joined
                            ? () {
                                Navigator.of(context).pop();
                                context.goPath('/server/${entry.id}');
                              }
                            : _join,
                        icon: _busy
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                entry.kind == DiscoverKind.servers
                                    ? joined
                                        ? Icons.open_in_new
                                        : Icons.login
                                    : Icons.smart_toy_outlined,
                                size: 19,
                              ),
                        label: Text(
                          entry.kind == DiscoverKind.servers
                              ? joined
                                  ? tr('Open server')
                                  : tr('Join server')
                              : tr('Add bot'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

