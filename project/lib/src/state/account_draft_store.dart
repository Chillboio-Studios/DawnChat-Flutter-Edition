import '../core/json.dart';
import 'draft_store.dart';
import 'settings_store.dart';

/// Account-aware facade over the otherwise in-memory [DraftStore].
///
/// Composer drafts are kept in one child store per `(host, userId)` scope, so
/// switching accounts neither shows the previous account's text/replies nor
/// discards the draft when the user switches back. The persistent-drafts
/// follow-up can replace the child-store backing with keys classified by
/// `AccountStorageKeys` (`draft.`/`drafts.`) without changing composer UI code.
class AccountDraftStore extends DraftStore {
  AccountDraftStore(this._settings) {
    _scopeKey = _currentScopeKey;
    _settings.addListener(_onSettingsChanged);
  }

  final SettingsStore _settings;
  final Map<String, DraftStore> _stores = {};
  late String _scopeKey;

  String get _currentScopeKey =>
      _settings.accountScope?.stableKey ?? 'device:anonymous';

  DraftStore get _current => _stores.putIfAbsent(_currentScopeKey, () {
    final store = DraftStore();
    store.addListener(_forwardChildNotification);
    return store;
  });

  void _forwardChildNotification() => notifyListeners();

  void _onSettingsChanged() {
    final next = _currentScopeKey;
    if (next == _scopeKey) return;
    _scopeKey = next;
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
  void setText(String channel, String text) =>
      _current.setText(channel, text);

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
  void dispose() {
    _settings.removeListener(_onSettingsChanged);
    for (final store in _stores.values) {
      store.removeListener(_forwardChildNotification);
      store.dispose();
    }
    _stores.clear();
    super.dispose();
  }
}
