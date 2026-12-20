import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:share_handler/share_handler.dart';

import '../api/client_store.dart';
import '../api/permissions.dart';
import '../core/i18n.dart';
import '../state/draft_store.dart';
import '../theme/tokens.dart';
import '../ui/channel/composer.dart';
import '../ui/widgets.dart';

/// Receives Android shares and routes them into a channel draft.
///
/// The plugin already copies content URIs into readable cache files. This
/// receiver owns only the app-side UX: pick a conversation, merge shared text
/// into its persistent composer draft, attach the shared files, and navigate
/// there. Sending remains explicit - sharing never bypasses the composer.
class ShareTargetReceiver extends StatefulWidget {
  const ShareTargetReceiver({
    super.key,
    required this.location,
    required this.child,
  });

  final String location;
  final Widget child;

  @override
  State<ShareTargetReceiver> createState() => _ShareTargetReceiverState();
}

class _ShareTargetReceiverState extends State<ShareTargetReceiver> {
  StreamSubscription<SharedMedia>? _sub;
  ClientStore? _store;
  final List<SharedMedia> _queue = [];
  String? _lastFingerprint;
  DateTime? _lastFingerprintAt;
  bool _handling = false;

  bool get _supported => !kIsWeb && Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    _store = context.read<ClientStore>();
    final handler = ShareHandler.instance;
    _sub = handler.sharedMediaStream.listen(_enqueue);
    unawaited(_loadInitial(handler));
    _store!.addListener(_tryHandlePending);
  }

  Future<void> _loadInitial(ShareHandlerPlatform handler) async {
    try {
      final media = await handler.getInitialSharedMedia();
      if (media == null) return;
      await handler.resetInitialSharedMedia();
      _enqueue(media);
    } catch (e) {
      debugPrint('Could not read initial Android share: $e');
    }
  }

  void _enqueue(SharedMedia media) {
    // Depending on engine startup timing the plugin can both store the cold
    // share and emit it on the event channel. Suppress only an immediate exact
    // duplicate; deliberately sharing identical content later still works.
    final fingerprint = _fingerprint(media);
    final now = DateTime.now();
    if (fingerprint == _lastFingerprint &&
        _lastFingerprintAt != null &&
        now.difference(_lastFingerprintAt!) < const Duration(seconds: 3)) {
      return;
    }
    _lastFingerprint = fingerprint;
    _lastFingerprintAt = now;
    // Shares queue instead of overwriting: rapid consecutive shares (the
    // plugin can deliver several picks back to back) must not discard each
    // other. They are handled strictly one at a time in arrival order.
    _queue.add(media);
    _tryHandlePending();
  }

  static String _fingerprint(SharedMedia media) => [
    media.content ?? '',
    media.conversationIdentifier ?? '',
    for (final attachment in media.attachments ?? const <SharedAttachment?>[])
      attachment?.path ?? '',
  ].join('\u0000');

  bool get _ready {
    final store = _store;
    return store != null &&
        store.authState == AuthState.loggedIn &&
        store.ready;
  }

  void _tryHandlePending() {
    if (!mounted || _handling || _queue.isEmpty || !_ready) return;
    final media = _queue.removeAt(0);
    _handling = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (mounted) await _handle(media);
      } catch (e) {
        debugPrint('Could not handle Android share: $e');
        if (mounted) {
          showSnack(context, tr('Could not open the shared content.'));
        }
      } finally {
        _handling = false;
        _tryHandlePending();
      }
    });
  }

  Future<void> _handle(SharedMedia media) async {
    final store = context.read<ClientStore>();
    final text = media.content?.trim() ?? '';
    final sharedAttachments = [
      for (final attachment in media.attachments ?? const <SharedAttachment?>[])
        if (attachment != null && attachment.path.isNotEmpty) attachment,
    ];

    // A direct-share shortcut can carry only a conversation id. We do not
    // publish dynamic shortcuts yet, but handling it keeps the intent useful
    // if one is restored from an older install.
    if (text.isEmpty && sharedAttachments.isEmpty) {
      final target = media.conversationIdentifier;
      if (target != null && store.channels.containsKey(target)) {
        _open(store.channels[target]!);
      }
      return;
    }

    final files = await _readAttachments(sharedAttachments);
    if (!mounted) return;
    final oversized = files.oversized;
    if (oversized.isNotEmpty) {
      showSnack(
        context,
        oversized.length == 1
            ? tr('{name} is too large to share (max {limit}).', {
                'name': oversized.first,
                'limit': _formatMb(files.limit),
              })
            : tr('{count} shared files are too large (max {limit}).', {
                'count': oversized.length,
                'limit': _formatMb(files.limit),
              }),
      );
    }
    if (text.isEmpty && files.items.isEmpty) {
      if (oversized.isEmpty) {
        showSnack(context, tr('The shared files could not be read.'));
      }
      return;
    }

    final direct = media.conversationIdentifier == null
        ? null
        : store.channels[media.conversationIdentifier];
    final channel =
        direct ??
        await showModalBottomSheet<Json>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (sheetContext) => ShareTargetPicker(
            hasAttachments: files.items.isNotEmpty,
            sharedText: text,
            attachmentCount: files.items.length,
          ),
        );
    if (!mounted || channel == null) return;

    final drafts = context.read<DraftStore>();
    final id = channel['_id'] as String;
    // Resolve the live route at handling time: the picker sheet can be open
    // for arbitrarily long, so a location captured when the share arrived is
    // stale by now and the current-channel test would misfire.
    final currentPath = _stripInstancePrefix(_currentLocation());
    final currentChannel = RegExp(
      r'(?:^|/)channel/([^/]+)',
    ).firstMatch(currentPath)?.group(1);

    if (text.isNotEmpty) {
      if (currentChannel == id) {
        // The live composer owns its TextEditingController. routeInsert is the
        // only path that updates it without discarding cursor-local text.
        drafts.requestInsert(text);
      } else {
        final existing = drafts.textFor(id);
        drafts.setText(id, existing.trim().isEmpty ? text : '$existing\n$text');
      }
    }
    if (files.items.isNotEmpty) addDraftFiles(context, id, files.items);
    _open(channel);
  }

  String _currentLocation() {
    if (!mounted) return widget.location;
    try {
      final uri = GoRouter.of(
        context,
      ).routeInformationProvider.value.uri;
      if (uri.path.isNotEmpty) return uri.path;
    } catch (_) {}
    return widget.location;
  }

  void _open(Json channel) {
    if (!mounted) return;
    final host = context.read<ClientStore>().host;
    final prefix = host == null ? '' : '/i/$host';
    GoRouter.of(context).go('$prefix${_channelPath(channel)}');
  }

  static String _stripInstancePrefix(String path) {
    final stripped = path.replaceFirst(RegExp(r'^/i/[^/]+'), '');
    return stripped.isEmpty ? '/' : stripped;
  }

  static String _channelPath(Json channel) {
    final id = channel['_id'] as String;
    final server = channel['server'] as String?;
    return server == null ? '/channel/$id' : '/server/$server/channel/$id';
  }

  static String _formatMb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';

  /// Reads shared files into memory with a hard size guard.
  ///
  /// The composer pipeline is byte-oriented end to end (draft persistence,
  /// upload multipart body), so full streaming would need a deep rework of
  /// the upload path; instead files larger than the server-enforced upload
  /// cap are refused up front with a user-facing error. That cap (default
  /// 20 MB, matching autumn's `file_upload_size_limit`) is exactly what the
  /// backend would reject anyway, so nothing uploadable is lost — while a
  /// multi-hundred-MB video no longer OOMs the process.
  Future<
    ({
      List<({String name, Uint8List bytes, String? mime})> items,
      List<String> oversized,
      int limit,
    })
  >
  _readAttachments(List<SharedAttachment> attachments) async {
    final store = _store;
    final limit = store?.api.config?.fileLimit('attachments') ?? 20000000;
    final out = <({String name, Uint8List bytes, String? mime})>[];
    final oversized = <String>[];
    for (final attachment in attachments) {
      var name = attachment.path.split(RegExp(r'[\\/]')).last;
      if (name.isEmpty) name = 'shared-file';
      try {
        final file = File(attachment.path);
        final length = await file.length();
        if (length > limit) {
          oversized.add(name);
          continue;
        }
        final bytes = await file.readAsBytes();
        out.add((name: name, bytes: bytes, mime: null));
      } catch (e) {
        debugPrint('Could not read shared attachment ${attachment.path}: $e');
      }
    }
    return (items: out, oversized: oversized, limit: limit);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _store?.removeListener(_tryHandlePending);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Channel picker shown for an incoming Android share.
class ShareTargetPicker extends StatefulWidget {
  const ShareTargetPicker({
    super.key,
    required this.hasAttachments,
    required this.sharedText,
    required this.attachmentCount,
  });

  final bool hasAttachments;
  final String sharedText;
  final int attachmentCount;

  @override
  State<ShareTargetPicker> createState() => _ShareTargetPickerState();
}

class _ShareTargetPickerState extends State<ShareTargetPicker> {
  final _queryCtl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _queryCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final channels = _eligibleChannels(store, widget.hasAttachments);
    final q = _query.trim().toLowerCase();
    final filtered = [
      for (final entry in channels)
        if (q.isEmpty ||
            entry.label.toLowerCase().contains(q) ||
            (entry.subtitle?.toLowerCase().contains(q) ?? false) ||
            (entry.serverName?.toLowerCase().contains(q) ?? false))
          entry,
    ];
    final height = MediaQuery.sizeOf(context).height;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height * .86),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.md, Gap.sm),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Share to DawnChat'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Close'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
            child: Container(
              padding: const EdgeInsets.all(Gap.md),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: br(Radii.lg),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.attachmentCount > 0
                        ? Icons.attach_file
                        : Icons.text_snippet_outlined,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: Gap.md),
                  Expanded(
                    child: Text(
                      widget.attachmentCount > 0
                          ? tr('{count} attachment(s){text}', {
                              'count': widget.attachmentCount,
                              'text': widget.sharedText.isEmpty
                                  ? ''
                                  : tr(' plus text'),
                            })
                          : widget.sharedText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.md, Gap.xl, Gap.sm),
            child: TextField(
              controller: _queryCtl,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr('Search channels'),
                isDense: true,
                filled: true,
                fillColor: cs.surfaceContainerHighest,
                border: OutlineInputBorder(
                  borderRadius: br(Radii.xl),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Flexible(
            child: filtered.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(Gap.xl),
                    child: Text(
                      tr('No channels can receive this share'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: Gap.l),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final entry = filtered[index];
                      return ListTile(
                        leading: Icon(entry.icon),
                        title: Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle:
                            entry.subtitle == null && entry.serverName == null
                            ? null
                            : Text(
                                [
                                  ?entry.subtitle,
                                  ?entry.serverName,
                                ].join(' - '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                        onTap: () => Navigator.pop(context, entry.channel),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _ShareChannelEntry {
  _ShareChannelEntry({
    required this.channel,
    required this.label,
    required this.icon,
    this.subtitle,
    this.serverName,
    required this.conversation,
  });

  final Json channel;
  final String label;
  final IconData icon;
  final String? subtitle;
  final String? serverName;
  final bool conversation;
}

List<_ShareChannelEntry> _eligibleChannels(
  ClientStore store,
  bool needsUpload,
) {
  final out = <_ShareChannelEntry>[];
  for (final channel in store.channels.values) {
    final id = channel['_id'] as String?;
    if (id == null || !store.channelVisible(id)) continue;
    final type = channel['channel_type'] as String?;
    final conversation =
        type == 'DirectMessage' || type == 'Group' || type == 'SavedMessages';
    if (!conversation && type != 'TextChannel') continue;
    if (!store.can(id, Perm.viewChannel) || !store.can(id, Perm.sendMessage)) {
      continue;
    }
    if (needsUpload && !store.can(id, Perm.uploadFiles)) continue;

    final label = switch (type) {
      'SavedMessages' => tr('Saved Notes'),
      'DirectMessage' => _dmLabel(store, channel),
      _ => channel['name'] as String? ?? tr('Unnamed'),
    };
    final serverId = channel['server'] as String?;
    out.add(
      _ShareChannelEntry(
        channel: channel,
        label: label,
        subtitle: type == 'DirectMessage'
            ? _dmTag(store, channel)
            : type == 'Group'
            ? tr('Group')
            : null,
        serverName: serverId == null
            ? null
            : store.servers[serverId]?['name'] as String?,
        icon: switch (type) {
          'SavedMessages' => Icons.sticky_note_2_outlined,
          'DirectMessage' => Icons.person_outline,
          'Group' => Icons.group_outlined,
          _ => Icons.tag,
        },
        conversation: conversation,
      ),
    );
  }
  out.sort((a, b) {
    if (a.conversation != b.conversation) return a.conversation ? -1 : 1;
    return a.label.toLowerCase().compareTo(b.label.toLowerCase());
  });
  return out;
}

String _dmLabel(ClientStore store, Json channel) {
  final recipients = [
    for (final id in (channel['recipients'] as List?) ?? const [])
      if (id is String) id,
  ];
  final other = recipients.firstWhere(
    (id) => id != store.userId,
    orElse: () => recipients.isEmpty ? '' : recipients.first,
  );
  return other.isEmpty ? tr('Unknown User') : store.displayName(other);
}

String? _dmTag(ClientStore store, Json channel) {
  final recipients = [
    for (final id in (channel['recipients'] as List?) ?? const [])
      if (id is String) id,
  ];
  final other = recipients.firstWhere(
    (id) => id != store.userId,
    orElse: () => recipients.isEmpty ? '' : recipients.first,
  );
  final user = store.user(other);
  return user == null ? null : store.userTag(user);
}
