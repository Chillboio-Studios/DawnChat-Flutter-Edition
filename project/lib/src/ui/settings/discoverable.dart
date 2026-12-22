import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/api_client.dart';
import '../../api/client_store.dart';
import '../../core/i18n.dart';
import '../../theme/tokens.dart';
import '../widgets.dart';

/// Shared Discover application status / submit widget for servers and bots.
/// Both endpoints expose the identical lifecycle (PUT/GET/DELETE
/// `/<kind>s/<id>/discover`), differing only in wording.
class DiscoverableStatus extends StatefulWidget {
  const DiscoverableStatus({
    super.key,
    required this.id,
    required this.kind,
    required this.listed,
  });

  final String id;

  /// Either `'server'` or `'bot'` — selects the endpoint and the noun used
  /// in the copy.
  final String kind;

  /// Whether the entity is already live in the directory. Parents source
  /// this from the entity itself (`discoverable` flag) so the "approved"
  /// state survives even while the request row is missing.
  final bool listed;

  @override
  State<DiscoverableStatus> createState() => _DiscoverableStatusState();
}

class _DiscoverableStatusState extends State<DiscoverableStatus> {
  Map<String, dynamic>? _status;
  String? _error;
  final _tagController = TextEditingController();

  /// The endpoint 404s when the entity has never applied — that is the
  /// normal "can submit" state, not a failure. Treating it as a load error
  /// hid the submit button behind a failure message, so nothing could
  /// ever apply from the app.
  bool _notFound = false;
  bool _busy = false;

  String get _endpoint => '/${widget.kind}s/${widget.id}/discover';
  String get _noun => widget.kind;

  @override
  void dispose() {
    _tagController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _status = null;
      _error = null;
      _notFound = false;
    });
    try {
      final r = await context.read<ClientStore>().api.get(_endpoint);
      if (mounted) {
        setState(
          () => _status = r is Map ? Map<String, dynamic>.from(r) : null,
        );
        // Prefill the tag editor with the approved tags so editing is
        // additive rather than retyping — but never overwrite text the
        // owner has already typed.
        if (_tagController.text.isEmpty && _status != null) {
          final tags =
              (_status!['tags'] as List?)?.map((t) => '$t').toList() ??
              const [];
          if (tags.isNotEmpty) _tagController.text = tags.join(', ');
        }
      }
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && e.status == 404) {
        setState(() => _notFound = true);
      } else {
        setState(() => _error = errorText(e));
      }
    }
  }

  Future<void> _act(String method) async {
    setState(() => _busy = true);
    try {
      final api = context.read<ClientStore>().api;
      switch (method) {
        case 'request':
          // Canonical Rust route is PUT /<kind>s/<id>/discover
          // (discover_add.rs); the Go backend matches it.
          await api.put(_endpoint, {});
        case 'cancel':
          await api.delete(_endpoint);
      }
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;

    Widget preview(String title, String body) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Gap.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
            ),
          ),
          Text(
            body,
            style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );

    Widget submitButton() => CategoryGroup(
      children: [
        CategoryButton(
          icon: const Icon(Icons.public),
          title: Text(tr('Submit to Discover')),
          description: Text(
            widget.kind == 'bot'
                ? tr('Allow others to find and add your bot from Discover')
                : tr('Allow others to join your server from Discover'),
          ),
          onTap: _busy ? null : () => _act('request'),
        ),
      ],
    );

    // Already discoverable: full self-service management view.
    if (widget.listed) {
      return _buildListed(context, preview);
    }

    if (_notFound) return submitButton();
    if (_status == null && _error != null) {
      return preview(
        tr("Can't get discover request status right now"),
        _error!,
      );
    }
    if (_status == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final status = _status!['status'];
    if (status == null) return submitButton();
    if (status == 'Pending' || status == 'UnderReview') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          preview(
            tr('Your $_noun is under review'),
            tr('Check back often to see if your $_noun has been approved!'),
          ),
          CategoryGroup(
            children: [
              CategoryButton(
                icon: const Icon(Icons.cancel_outlined),
                title: Text(tr('Cancel discover request')),
                description: Text(
                  tr(
                    'Cancel your discover request and remove it from the review queue',
                  ),
                ),
                onTap: _busy ? null : () => _act('cancel'),
              ),
            ],
          ),
        ],
      );
    }
    if (status is Map && status.containsKey('Denied')) {
      final reason = status['Denied'];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          preview(
            tr('Your discover request has been denied'),
            '${reason != null ? '${tr('Reason:')} $reason\n' : ''}${tr('You can request again below')}',
          ),
          submitButton(),
        ],
      );
    }
    if (status is Map && status.containsKey('Removed')) {
      final reason = status['Removed'];
      return preview(
        tr('Your discover request has been removed'),
        reason != null
            ? '${tr('Reason:')} $reason ${tr('Contact support for more information.')}'
            : '',
      );
    }
    return submitButton();
  }

  Future<void> _proposeTags() async {
    setState(() => _busy = true);
    try {
      final tags = _tagController.text
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toList();
      await context.read<ClientStore>().api.put(
        '$_endpoint/listing',
        {'tags': tags},
      );
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final yes = await confirm(
      context,
      tr('Remove from Discover?'),
      tr(
        'Your $_noun will be unlisted immediately. You can apply again later, '
        'but the application will go through review as a fresh request.',
      ),
      action: tr('Remove'),
    );
    if (!yes || !mounted) return;
    await _act('cancel');
  }

  /// Self-service management view for a live listing: what the public
  /// currently sees, owner-proposed tags awaiting staff review, divergence
  /// notices, and immediate self-removal.
  Widget _buildListed(
    BuildContext context,
    Widget Function(String, String) preview,
  ) {
    final cs = context.cs;
    final status = _status;
    if (status == null && _error != null) {
      return preview(tr("Can't get discover listing right now"), _error!);
    }
    if (status == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final listing = (status['listing'] as Map?)?.cast<String, dynamic>();
    final live = (status['live'] as Map?)?.cast<String, dynamic>();
    final tags =
        (status['tags'] as List?)?.map((t) => '$t').toList() ?? const [];
    final proposed =
        (status['proposed_tags'] as List?)?.map((t) => '$t').toList() ??
        const [];
    final changesPending = status['changes_pending'] == true;

    // The listing snapshot is what the public directory renders. When no
    // snapshot exists yet (rows approved before moderated listings), the
    // directory still renders live values — mirror that fallback here so
    // the owner sees an honest preview.
    final shown = listing ?? live;
    final shownName = shown?['name'] as String? ?? '';
    final shownDescription = shown?['description'] as String? ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        preview(
          tr('This $_noun is live in Discover'),
          shownDescription.isEmpty
              ? shownName
              : '$shownName — $shownDescription',
        ),
        if (changesPending)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: Gap.md),
            padding: const EdgeInsets.all(Gap.md),
            decoration: BoxDecoration(
              color: cs.tertiaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              tr(
                'Recent changes to your $_noun are awaiting staff review. '
                'The public listing keeps showing the last approved version until then.',
              ),
              style: TextStyle(fontSize: 13, color: cs.onTertiaryContainer),
            ),
          ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(Gap.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                tr('Listing tags'),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              if (tags.isNotEmpty)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in tags)
                      Chip(label: Text(tag), visualDensity: VisualDensity.compact),
                  ],
                )
              else
                Text(
                  tr('No tags yet — tags help people find your $_noun.'),
                  style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                ),
              if (proposed.isNotEmpty)
                Text(
                  '${tr('Awaiting review:')} ${proposed.join(', ')}',
                  style: TextStyle(
                    fontSize: 13,
                    fontStyle: FontStyle.italic,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              TextField(
                controller: _tagController,
                enabled: !_busy,
                decoration: InputDecoration(
                  hintText: tr('comma, separated, tags'),
                  helperText: tr(
                    'Tag changes go live after staff approve them.',
                  ),
                  isDense: true,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: _busy ? null : _proposeTags,
                  child: Text(tr('Submit tags for review')),
                ),
              ),
            ],
          ),
        ),
        CategoryGroup(
          children: [
            CategoryButton(
              icon: Icon(Icons.public_off, color: cs.error),
              title: Text(tr('Remove from Discover')),
              description: Text(
                tr('Unlist this $_noun immediately — you can reapply later'),
              ),
              destructive: true,
              onTap: _busy ? null : _remove,
            ),
          ],
        ),
      ],
    );
  }
}
