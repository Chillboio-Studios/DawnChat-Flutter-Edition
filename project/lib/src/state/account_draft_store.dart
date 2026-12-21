import 'dart:async';

import '../core/json.dart';
import 'draft_store.dart';
import 'settings_store.dart';

/// Logical SettingsStore key holding the serialised draft document. The
/// `draft.` prefix classifies it as account-scoped (see AccountStorageKeys).
const _persistedDraftsKey = 'draft.channels';

/// Account-aware facade over [DraftStore] children backed by SettingsStore.
///
/// Composer drafts are kept in one child store per `(host, userId)` scope, so
/// switching accounts neither shows the previous account's text/replies nor
/// discards the draft when the user switches back. Each child persists its
/// channels under [_persistedDraftsKey] for ITS OWN scope — writes go through
/// [SettingsStore.setAccountValueFor] with the captured scope, so a debounced
/// write can never spill into the account the user switched to mid-flight.
///
/// Persisted per channel: text, reply intents, the editing message id and
/// attachment metadata (`DraftFile.restored` markers; bytes never persist).
/// Entries become empty on send/discard and drop out of the document; drafts
/// for channels deleted server-side are pruned through [pruneChannel], which
/// ClientStore invokes via `SettingsStore.pruneChannelDraft`.
class AccountDraftStore extends DraftStore {
  AccountDraftStore(this._settings) {
    _scopeKey = _currentScopeKey;
    _settings.addListener(_onSettingsChanged);
    _settings.pruneChannelDraft ??= pruneChannel;
    _settings.pruneDraftsMissingChannels ??= pruneChannels;
  }

  final SettingsStore _settings;
  final Map<String, DraftStore> _stores = {};
  final Map<String, AccountScope?> _scopes = {};
  late String _scopeKey;
  int _scopeVersion = 0;

  @override
  int get scopeVersion => _scopeVersion;

  String get _currentScopeKey =>
      _settings.accountScope?.stableKey ?? 'device:anonymous';

  DraftStore get _current {
    final scopeKey = _currentScopeKey;
    return _stores.putIfAbsent(scopeKey, () {
      final scope = _settings.accountScope;
      _scopes[scopeKey] = scope;
      final store = DraftStore();
      if (scope != null) {
        final saved = _settings.accountValueFor<Map>(
          scope,
          _persistedDraftsKey,
        );
        if (saved != null) store.importDrafts(saved);
        store.onMutated = () => _schedulePersist(scopeKey);
      }
      store.addListener(_forwardChildNotification);
      return store;
    });
  }

  // ----- persistence -----

  final Map<String, Timer> _persistTimers = {};
  static const _persistDelay = Duration(milliseconds: 350);

  void _schedulePersist(String scopeKey) {
    _persistTimers[scopeKey]?.cancel();
    _persistTimers[scopeKey] = Timer(_persistDelay, () {
      _persistTimers.remove(scopeKey);
      _persistNow(scopeKey);
    });
  }

  /// Serialises the child store for [scopeKey] and writes it under the scope
  /// captured when that store was created — never the currently-active scope.
  ///
  /// A store created during the transient logged-out window of an account
  /// switch captured a null scope. Rather than dropping the write (silent
  /// draft loss), the scope is re-resolved at write time from the known
  /// account sessions; if it is still unresolvable the write defers until
  /// the next settings change, when [_onSettingsChanged] retries it.
  void _persistNow(String scopeKey) {
    final store = _stores[scopeKey];
    if (store == null) return;
    var scope = _scopes[scopeKey];
    if (scope == null) {
      scope = _resolveScope(scopeKey);
      if (scope == null) return;
      _scopes[scopeKey] = scope;
      store.onMutated ??= () => _schedulePersist(scopeKey);
    }
    final doc = store.exportDrafts();
    unawaited(
      _settings.setAccountValueFor(
        scope,
        _persistedDraftsKey,
        doc.isEmpty ? null : doc,
      ),
    );
  }

  /// Finds the account session matching [scopeKey], if one is still present.
  AccountScope? _resolveScope(String scopeKey) {
    for (final session in _settings.accountSessions) {
      if (session.scope.stableKey == scopeKey) return session.scope;
    }
    return null;
  }

  /// Moves drafts out of a child store created in the transient logged-out
  /// window into the now-active account store. The orphan text was typed by
  /// this user moments ago on this device; adopting it (orphan wins on a
  /// per-channel conflict because it is the most recently typed) is strictly
  /// better than the silent loss the window used to cause.
  void _adoptOrphanedDrafts(String orphanKey, DraftStore target) {
    final orphan = _stores[orphanKey];
    if (orphan == null || orphan.draftChannels.isEmpty) return;
    target.importDrafts(orphan.exportDrafts());
    for (final channel in orphan.draftChannels.toList()) {
      orphan.dropChannel(channel);
    }
    final targetKey = _currentScopeKey;
    if (_scopes[targetKey] != null) _schedulePersist(targetKey);
  }

  void _flushAll() {
    for (final timer in _persistTimers.values) {
      timer.cancel();
    }
    final keys = _persistTimers.keys.toList();
    _persistTimers.clear();
    for (final key in keys) {
      _persistNow(key);
    }
  }

  /// Drops the draft of a single channel in the ACTIVE scope (wired by
  /// ClientStore for server-side channel deletion).
  void pruneChannel(String channelId) {
    _current.dropChannel(channelId);
  }

  /// Drops drafts for channels failing [isAlive] in the active scope.
  @override
  void pruneChannels(bool Function(String channelId) isAlive) =>
      _current.pruneChannels(isAlive);

  void _forwardChildNotification() => notifyListeners();

  void _pruneRemovedAccounts() {
    final known = {
      for (final session in _settings.accountSessions) session.scope.stableKey,
    };
    for (final scopeKey in _stores.keys.toList()) {
      if (scopeKey == 'device:anonymous' || known.contains(scopeKey)) continue;
      _persistTimers.remove(scopeKey)?.cancel();
      final store = _stores.remove(scopeKey)!;
      _scopes.remove(scopeKey);
      store.onMutated = null;
      store.removeListener(_forwardChildNotification);
      store.dispose();
    }
  }

  void _onSettingsChanged() {
    _pruneRemovedAccounts();
    final next = _currentScopeKey;
    if (next != 'device:anonymous') {
      // The transient logged-out window of an account switch has resolved.
      // Adopt anything typed into the anonymous child during that window
      // into the now-active account and retry deferred persistence writes.
      _adoptOrphanedDrafts('device:anonymous', _current);
      for (final entry in _scopes.entries.toList()) {
        if (entry.value != null) continue;
        if (entry.key == 'device:anonymous') continue;
        final resolved = _resolveScope(entry.key);
        if (resolved != null) {
          _scopes[entry.key] = resolved;
          final child = _stores[entry.key];
          if (child != null && child.onMutated == null) {
            child.onMutated = () => _schedulePersist(entry.key);
          }
          _persistNow(entry.key);
        }
      }
    }
    if (next == _scopeKey) return;
    // The outgoing scope may hold a debounced write; flushing now keeps the
    // write inside the account that produced it even though the SharedPrefs
    // target is already scope-pinned.
    _flushAll();
    _scopeKey = next;
    _scopeVersion++;
    notifyListeners();
  }

  @override
  List<({String id, bool mention})> repliesFor(String channel) =>
      _current.repliesFor(channel);

  @override
  void addReply(Json message, String myId) => _current.addReply(message, myId);

  @override
  void removeReply(String channel, String id) =>
      _current.removeReply(channel, id);

  @override
  void toggleMention(String channel, String id) =>
      _current.toggleMention(channel, id);

  @override
  void clearReplies(String channel) => _current.clearReplies(channel);

  @override
  String? editingIn(String channel) => _current.editingIn(channel);

  @override
  void setEditing(String channel, String? messageId) =>
      _current.setEditing(channel, messageId);

  @override
  Set<String> get editLastRequested => _current.editLastRequested;

  @override
  void requestEditLast(String channel) => _current.requestEditLast(channel);

  @override
  String textFor(String channel) => _current.textFor(channel);

  @override
  void setText(String channel, String text) => _current.setText(channel, text);

  @override
  void requestInsert(String text) => _current.requestInsert(text);

  @override
  String? takeInsert() => _current.takeInsert();

  @override
  List<DraftFile> filesFor(String channel) => _current.filesFor(channel);

  @override
  void addFile(String channel, DraftFile f) => _current.addFile(channel, f);

  @override
  void removeFile(String channel, String id) =>
      _current.removeFile(channel, id);

  @override
  void toggleSpoiler(String channel, String id) =>
      _current.toggleSpoiler(channel, id);

  @override
  void clearFiles(String channel) => _current.clearFiles(channel);

  @override
  void dropChannel(String channel) => _current.dropChannel(channel);

  @override
  Set<String> get draftChannels => _current.draftChannels;

  @override
  void dispose() {
    if (_settings.pruneChannelDraft == pruneChannel) {
      _settings.pruneChannelDraft = null;
    }
    if (_settings.pruneDraftsMissingChannels == pruneChannels) {
      _settings.pruneDraftsMissingChannels = null;
    }
    _settings.removeListener(_onSettingsChanged);
    _flushAll();
    for (final store in _stores.values) {
      store.onMutated = null;
      store.removeListener(_forwardChildNotification);
      store.dispose();
    }
    _stores.clear();
    _scopes.clear();
    super.dispose();
  }
}
