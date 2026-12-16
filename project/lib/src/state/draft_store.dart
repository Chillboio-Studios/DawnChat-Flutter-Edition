import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../core/json.dart';

/// Per-channel composer state shared between the message list, toolbar and composer.
///
/// Drafts optionally persist through [onMutated]/[exportDrafts]/[importDrafts];
/// the account-aware facade supplies those hooks so text, replies, edit state
/// and attachment metadata survive restarts per account.
class DraftStore extends ChangeNotifier {
  final Map<String, List<({String id, bool mention})>> _replies = {};
  final Map<String, String> _editing = {};
  final Map<String, String> _text = {};

  /// Called after every persisted mutation (text, replies, editing, files).
  /// Transient signals ([requestInsert], [requestEditLast]) do not fire it.
  void Function()? onMutated;

  /// Identity generation of the account scope backing this store. The plain
  /// in-memory store never changes scope; AccountDraftStore increments this
  /// so widgets can replace controller-owned text instead of accidentally
  /// saving the outgoing account's composer contents into the incoming one.
  int get scopeVersion => 0;

  List<({String id, bool mention})> repliesFor(String channel) =>
      _replies[channel] ?? const [];

  void addReply(Json message, String myId) {
    final ch = message['channel'] as String;
    final list = _replies[ch] ??= [];
    final id = message['_id'] as String;
    if (list.any((r) => r.id == id) || list.length >= 5) return;
    list.add((id: id, mention: message['author'] != myId));
    _mutated();
  }

  void removeReply(String channel, String id) {
    _replies[channel]?.removeWhere((r) => r.id == id);
    _mutated();
  }

  void toggleMention(String channel, String id) {
    final list = _replies[channel];
    if (list == null) return;
    final i = list.indexWhere((r) => r.id == id);
    if (i < 0) return;
    list[i] = (id: id, mention: !list[i].mention);
    _mutated();
  }

  void clearReplies(String channel) {
    _replies.remove(channel);
    _mutated();
  }

  String? editingIn(String channel) => _editing[channel];

  void setEditing(String channel, String? messageId) {
    if (messageId == null) {
      _editing.remove(channel);
    } else {
      _editing[channel] = messageId;
    }
    _mutated();
  }

  /// Set when the user presses Up on an empty composer; the list picks the latest own message.
  final Set<String> editLastRequested = {};
  void requestEditLast(String channel) {
    editLastRequested.add(channel);
    notifyListeners();
  }

  String textFor(String channel) => _text[channel] ?? '';
  void setText(String channel, String text) {
    if (text.isEmpty) {
      _text.remove(channel);
    } else {
      _text[channel] = text;
    }
    // Persisted but intentionally not notified: composer widgets own the
    // TextEditingController and per-keystroke rebuilds are unwanted.
    _mutated(notify: false);
  }

  /// Text another widget wants inserted at the composer cursor (e.g. "Mention" menu action).
  String? _pendingInsert;
  void requestInsert(String text) {
    _pendingInsert = text;
    notifyListeners();
  }

  String? takeInsert() {
    final t = _pendingInsert;
    _pendingInsert = null;
    return t;
  }

  final Map<String, List<DraftFile>> _files = {};
  List<DraftFile> filesFor(String channel) => _files[channel] ?? const [];

  void addFile(String channel, DraftFile f) {
    (_files[channel] ??= []).add(f);
    _mutated();
  }

  void removeFile(String channel, String id) {
    _files[channel]?.removeWhere((f) => f.id == id);
    _mutated();
  }

  void toggleSpoiler(String channel, String id) {
    final f = _files[channel]?.where((f) => f.id == id).firstOrNull;
    if (f == null) return;
    f.spoiler = !f.spoiler;
    _mutated();
  }

  void clearFiles(String channel) {
    _files.remove(channel);
    _mutated();
  }

  /// Drops every draft entry for [channel] (send/discard/dead-channel prune).
  void dropChannel(String channel) {
    _replies.remove(channel);
    _editing.remove(channel);
    _text.remove(channel);
    _files.remove(channel);
    _mutated();
  }

  void _mutated({bool notify = true}) {
    onMutated?.call();
    if (notify) notifyListeners();
  }

  /// True when nothing about the channel is worth persisting; persisted
  /// entries with no content are dropped so send/discard prunes itself.
  bool _channelIsEmpty(String channel) =>
      (_text[channel]?.isEmpty ?? true) &&
      (_replies[channel]?.isEmpty ?? true) &&
      _editing[channel] == null &&
      (_files[channel]?.isEmpty ?? true);

  /// All channel ids that currently hold any draft state.
  Set<String> get draftChannels => {
    ..._text.keys,
    ..._replies.keys,
    ..._editing.keys,
    ..._files.keys,
  }.where((c) => !_channelIsEmpty(c)).toSet();

  /// Removes draft state for channels failing [isAlive]. Used to prune drafts
  /// of channels the server deleted while the client was away.
  void pruneChannels(bool Function(String channelId) isAlive) {
    var changed = false;
    for (final channel in draftChannels) {
      if (!isAlive(channel)) {
        _replies.remove(channel);
        _editing.remove(channel);
        _text.remove(channel);
        _files.remove(channel);
        changed = true;
      }
    }
    if (changed) _mutated();
  }

  /// Serialisable draft document (the `draft.channels` logical key):
  /// `{channelId: {t, r: [{id, m}], e, f: [{id, n, mime, s, z}]}}`.
  ///
  /// Attachment bytes are never persisted — only metadata — because file
  /// contents do not belong in settings storage. Restored files come back
  /// marked [DraftFile.restored] and are skipped by the upload path.
  Map<String, dynamic> exportDrafts() {
    final out = <String, dynamic>{};
    for (final channel in draftChannels) {
      final entry = <String, dynamic>{};
      final text = _text[channel];
      if (text != null && text.isNotEmpty) entry['t'] = text;
      final replies = _replies[channel];
      if (replies != null && replies.isNotEmpty) {
        entry['r'] = [
          for (final r in replies) {'id': r.id, 'm': r.mention},
        ];
      }
      final editing = _editing[channel];
      if (editing != null) entry['e'] = editing;
      final files = _files[channel];
      if (files != null && files.isNotEmpty) {
        entry['f'] = [
          for (final f in files)
            {
              'id': f.id,
              'n': f.name,
              'mime': f.mime,
              if (f.spoiler) 's': true,
              'z': f.restored ? f.restoredSize ?? 0 : f.bytes.length,
            },
        ];
      }
      if (entry.isNotEmpty) out[channel] = entry;
    }
    return out;
  }

  /// Restores a document produced by [exportDrafts]; invalid entries are
  /// skipped. Restored files carry metadata only and no uploadable bytes.
  void importDrafts(Map<dynamic, dynamic> data) {
    for (final entry in data.entries) {
      final channel = entry.key;
      final value = entry.value;
      if (channel is! String || value is! Map) continue;
      final text = value['t'];
      if (text is String && text.isNotEmpty) _text[channel] = text;
      final replies = value['r'];
      if (replies is List) {
        final list = <({String id, bool mention})>[];
        for (final r in replies) {
          if (r is Map && r['id'] is String) {
            list.add((id: r['id'] as String, mention: r['m'] == true));
          }
          if (list.length >= 5) break;
        }
        if (list.isNotEmpty) _replies[channel] = list;
      }
      final editing = value['e'];
      if (editing is String && editing.isNotEmpty) _editing[channel] = editing;
      final files = value['f'];
      if (files is List) {
        for (final f in files) {
          if (f is! Map) continue;
          final id = f['id'];
          final name = f['n'];
          final mime = f['mime'];
          if (id is! String || name is! String || mime is! String) continue;
          (_files[channel] ??= []).add(
            DraftFile(
              id: id,
              name: name,
              mime: mime,
              bytes: Uint8List(0),
              spoiler: f['s'] == true,
              restored: true,
              restoredSize: (f['z'] as num?)?.toInt(),
            ),
          );
        }
        if (_files[channel]?.isEmpty ?? false) _files.remove(channel);
      }
    }
  }
}

class DraftFile {
  DraftFile({
    required this.id,
    required this.name,
    required this.mime,
    required this.bytes,
    this.spoiler = false,
    this.restored = false,
    this.restoredSize,
  });
  final String id, name, mime;
  final Uint8List bytes;
  bool spoiler;

  /// True for metadata-only attachments restored from persistent drafts.
  /// Their bytes are gone; the composer shows them but never uploads them.
  final bool restored;

  /// Byte length remembered for a restored attachment. Kept separately
  /// because [bytes] is intentionally empty and must never round-trip as a
  /// zero-byte upload or a zero-byte persisted size.
  final int? restoredSize;

  int get displaySize => restored ? restoredSize ?? 0 : bytes.length;
}
