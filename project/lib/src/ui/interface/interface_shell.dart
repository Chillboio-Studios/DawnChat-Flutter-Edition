import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../api/client_store.dart';
import '../../keybinds/keybinds.dart';
import '../../router.dart';
import '../../state/settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/tokens.dart';
import '../../share/share_target.dart';
import '../../voice/voice_manager.dart';
import '../voice/voice_ui.dart';
import '../widgets.dart';
import 'server_rail.dart';
import 'impersonation_banner.dart';
import 'sidebars.dart';
import '../../core/i18n.dart';
import '../../core/updater.dart';
import '../quick_switcher.dart';
import '../settings/settings_pages.dart';

/// Parsed in-app location used to pick sidebars.
class NavTarget {
  NavTarget(this.serverId, this.channelId, this.discover);
  final String? serverId;
  final String? channelId;
  final bool discover;

  static NavTarget parse(String location, ClientStore store) {
    final seg = relPath(location)
        .split('/')
        .where((e) => e.isNotEmpty)
        .toList();
    String? server, channel;
    var discover = false;
    for (var i = 0; i < seg.length; i++) {
      if (seg[i] == 'server' && i + 1 < seg.length) server = seg[i + 1];
      if (seg[i] == 'channel' && i + 1 < seg.length) channel = seg[i + 1];
      if (seg[i] == 'discover') discover = true;
    }
    if (server == null && channel != null) {
      server = store.channels[channel]?['server'] as String?;
    }
    return NavTarget(server, channel, discover);
  }
}

class InterfaceShell extends StatefulWidget {
  const InterfaceShell({
    super.key,
    required this.location,
    required this.child,
  });
  final String location;
  final Widget child;

  @override
  State<InterfaceShell> createState() => _InterfaceShellState();
}

class _InterfaceShellState extends State<InterfaceShell> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _quickSwitcher = QuickSwitcherController();
  late final VoiceManager _voice;
  late final ClientStore _store;
  late final SoundService _sounds;
  late final KeybindDispatcher _keybinds;
  DesktopUpdater? _updater;
  String? _promptedUpdateTag;
  StreamSubscription<Json>? _eventsSub;
  bool _quickSwitcherOpen = false;

  /// Channel currently ringing (incoming or outgoing), if any.
  String? _ringingChannel;
  bool _ringingIncoming = false;

  @override
  void initState() {
    super.initState();
    _voice = context.read<VoiceManager>();
    _voice.lastError.addListener(_onVoiceError);
    _store = context.read<ClientStore>();
    _sounds = context.read<SoundService>();
    _store.dmCall.addListener(_onCallUpdate);
    _eventsSub = _store.events.listen(_onStoreEvent);
    if (updaterSupported) {
      try {
        _updater = context.read<DesktopUpdater>();
        _updater?.addListener(_onUpdaterChange);
      } catch (_) {
        // Widget tests may mount InterfaceShell without a DesktopUpdater provider.
      }
    }
    _keybinds = KeybindDispatcher(context.read<SettingsStore>());
    _keybinds.listen(AppKeybindAction.quickSwitch, () {
      if (_store.authState == AuthState.loggedIn && _store.ready) {
        _toggleQuickSwitcher();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      recordQuickSwitchChannel(
        _store.settings,
        _channelIdFromLocation(widget.location),
      );
      _checkChangelog();
      _onUpdaterChange();
    });
  }

  void _onUpdaterChange() {
    if (!mounted) return;
    final updater = _updater;
    if (updater == null) return;
    final status = updater.status;
    if (status != UpdateStatus.available &&
        status != UpdateStatus.downloading &&
        status != UpdateStatus.readyToApply) {
      return;
    }
    final info = updater.update;
    if (info == null || _promptedUpdateTag == info.tag) return;
    _promptedUpdateTag = info.tag;
    _showUpdateDialog(updater, info);
  }

  Future<void> _showUpdateDialog(
    DesktopUpdater updater,
    UpdateInfo info,
  ) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AnimatedBuilder(
        animation: updater,
        builder: (c, _) {
          final status = updater.status;
          final busy =
              status == UpdateStatus.downloading ||
              status == UpdateStatus.applying;
          final ready = status == UpdateStatus.readyToApply;
          final pct = (updater.downloadProgress * 100).toStringAsFixed(0);
          return AlertDialog(
            title: Text(tr('Update available')),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('DawnChat {v} is available.', {'v': info.versionLabel}),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (info.notes.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: SingleChildScrollView(
                        child: Text(
                          info.notes,
                          style: const TextStyle(fontSize: 12),
                          maxLines: 12,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  if (status == UpdateStatus.downloading) ...[
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: updater.downloadProgress > 0
                          ? updater.downloadProgress
                          : null,
                    ),
                    const SizedBox(height: 4),
                    Text('$pct%', style: const TextStyle(fontSize: 11)),
                  ] else if (status == UpdateStatus.applying) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 4),
                    Text(
                      tr('Launching updater...'),
                      style: const TextStyle(fontSize: 11),
                    ),
                  ] else if (status == UpdateStatus.error &&
                      (updater.errorMessage ?? '').isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      updater.errorMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(c).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: status == UpdateStatus.applying
                    ? null
                    : () => Navigator.pop(c),
                child: Text(tr('Later')),
              ),
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        if (!ready) {
                          await updater.download();
                        }
                        if (updater.status == UpdateStatus.readyToApply) {
                          await updater.applyAndRestart();
                        }
                      },
                child: Text(ready ? tr('Restart & install') : tr('Update now')),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Shows the "What's new" dialog once per new changelog entry,
  /// mirroring the web client's release-notes flow.
  Future<void> _checkChangelog() async {
    if (!mounted) return;
    final store = context.read<ClientStore>();
    final settings = context.read<SettingsStore>();
    final entry = await fetchLatestChangelog(store);
    if (entry == null || !mounted) return;

    final seen =
        (settings.raw<Map>('sync.releaseNotes')?['lastSeenId'] as String?) ??
        '';
    final id = entry['id'] as String? ?? '';
    if (id.isEmpty || id == seen) return;

    settings.setRaw('sync.releaseNotes', {
      'lastSeenId': id,
      'lastSeenAt': entry['published_at'] ?? '',
    }, syncKey: 'release-notes');

    if (!mounted) return;
    await showChangelogEntry(context, entry);
  }

  @override
  void dispose() {
    _keybinds.dispose();
    _updater?.removeListener(_onUpdaterChange);
    _voice.lastError.removeListener(_onVoiceError);
    _store.dmCall.removeListener(_onCallUpdate);
    _eventsSub?.cancel();
    super.dispose();
  }

  String? _channelIdFromLocation(String location) =>
      RegExp(r'(?:^|/)channel/([^/]+)').firstMatch(relPath(location))?.group(1);

  void _toggleQuickSwitcher() {
    if (_quickSwitcherOpen) {
      _quickSwitcher.close();
    } else {
      _openQuickSwitcher();
    }
  }

  void _openQuickSwitcher() {
    if (_quickSwitcherOpen || !mounted) return;
    _quickSwitcherOpen = true;
    showQuickSwitcher(context, controller: _quickSwitcher).whenComplete(() {
      _quickSwitcherOpen = false;
    });
  }

  void _stopRing() {
    _ringingChannel = null;
    _sounds.stop();
  }

  /// Handles `VoiceCallUpdate` events: rings for incoming DM/group calls and
  /// plays the outgoing tone while our own call is ringing.
  void _onCallUpdate() {
    final e = _store.dmCall.value;
    if (e == null) return;
    final channelId = e['channel_id'] as String?;
    if (channelId == null) return;

    if (e['ended'] == true) {
      if (_ringingChannel == channelId) _stopRing();
      return;
    }

    final mine = e['initiator_id'] == _store.userId;
    if (mine) {
      // Outgoing ring — skip if we're already ringing for this call.
      if (_ringingChannel == channelId) return;
      _stopRing();
      _ringingChannel = channelId;
      _ringingIncoming = false;
      _sounds.play('ringtoneOutgoing', loop: true);
      return;
    }

    // Incoming ring — only for unmuted DM/group channels we're a member of.
    final c = _store.channels[channelId];
    if (c == null) return;
    final type = c['channel_type'] as String?;
    if (type != 'DirectMessage' && type != 'Group') return;
    if (_store.isMuted(channelId)) return;
    final recipients = (c['recipients'] as List?)?.cast<String>() ?? const [];
    if (!recipients.contains(_store.userId)) return;
    if (_ringingChannel == channelId) return;
    _stopRing();
    _ringingChannel = channelId;
    _ringingIncoming = true;
    _sounds.play('ringtoneIncoming', loop: true);
  }

  /// Stops the ring when the call is answered: for outgoing rings any other
  /// participant joining ends it; for incoming rings our own join does.
  void _onStoreEvent(Json e) {
    if (e['type'] != 'VoiceChannelJoin' || e['id'] != _ringingChannel) return;
    final uid = (e['state'] as Map?)?['id'] as String?;
    if (uid == null) return;
    // Outgoing: any join (including our own reconnect) ends the ring.
    // Incoming: only our own join answers the call.
    if (!_ringingIncoming || uid == _store.userId) _stopRing();
  }

  void _onVoiceError() {
    final e = _voice.lastError.value;
    if (e != null && mounted) showSnack(context, e);
  }

  /// The change-set instance already shown — the web client only shows the
  /// policy dialog once per session per set of changes.
  List<Json>? _shownPolicyChanges;

  Future<void> _showPolicyChange(ClientStore store) async {
    final changes = store.policyChanges;
    if (changes == null ||
        changes.isEmpty ||
        identical(changes, _shownPolicyChanges)) {
      return;
    }
    _shownPolicyChanges = changes;
    await showDialog<void>(
      context: context,
      builder: (_) => _PolicyChangeDialog(store: store, changes: changes),
    );
  }

  @override
  void didUpdateWidget(InterfaceShell old) {
    super.didUpdateWidget(old);
    if (old.location != widget.location) {
      _trackPath();
      // Every navigation closes the drawer: destinations that render the
      // navigation surface full-screen (server/channel browsing on phones)
      // make it redundant, and every other destination means the user has
      // chosen what they were browsing for.
      _scaffold.currentState?.closeDrawer();
    }
  }

  void _trackPath() {
    final s = context.read<SettingsStore>();
    final rel = relPath(widget.location);
    // Settings notify listeners, which is illegal while the tree is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      s.lastActivePath = rel;
      recordQuickSwitchChannel(s, _channelIdFromLocation(rel));
      final m = RegExp(r'^/server/([^/]+)').firstMatch(rel);
      if (m != null) {
        s.setRaw('layout.server.${m.group(1)}', rel);
        s.setRaw('layout.lastServer', m.group(1));
      }
      if (rel.startsWith('/discover')) s.setRaw('layout.discover', rel);
    });
  }

  /// Whether the Android-style primary navigation should remain visible.
  /// Channel composition hides it, matching the mobile upstream where chat is
  /// pushed above the tabbed main screen.
  bool _showPhoneTabs(String path, NavTarget target) {
    if (target.channelId != null) return false;
    if (target.serverId != null) return true;
    return path == '/' ||
        path == '/app' ||
        path.startsWith('/communities') ||
        path.startsWith('/conversations') ||
        path.startsWith('/friends') ||
        path.startsWith('/drafts');
  }

  int _phoneTabIndex(String path, NavTarget target) {
    if (path.startsWith('/communities') || target.serverId != null) return 0;
    if (path.startsWith('/conversations') ||
        path.startsWith('/friends') ||
        path.startsWith('/drafts')) {
      return 1;
    }
    return 2;
  }

  void _openPhoneTab(int index) {
    context.goPath(switch (index) {
      0 => communitiesTargetPath(_store, context.read<SettingsStore>()),
      1 => '/conversations',
      _ => '/app',
    });
  }

  /// Logical parent for system-back "up" navigation. In-app navigation uses
  /// `go` everywhere, so without this the Android back button either exits
  /// the app or jumps somewhere meaningless instead of walking up the
  /// hierarchy the way every mobile user expects. Returns null at the top
  /// level, where the system default (background the app) is correct.
  static String? _upTargetFor(String path) {
    String stripMessage(String p) {
      // /server/x/channel/y/<message> and /channel/y/<message> lose the
      // deep-linked message segment first, then walk up normally.
      final m = RegExp(r'^(.*)/channel/([^/]+)/[^/]+$').firstMatch(p);
      return m != null ? '${m.group(1)}/channel/${m.group(2)}' : p;
    }

    final p = stripMessage(path);
    final serverChannel = RegExp(r'^/server/([^/]+)/channel/[^/]+$')
        .firstMatch(p);
    if (serverChannel != null) return '/server/${serverChannel.group(1)}';
    if (RegExp(r'^/channel/[^/]+$').hasMatch(p)) return '/conversations';
    // Server browsing (/server/x) is a bottom-tab root — like the other tab
    // roots it has no logical parent, so back backgrounds the app there.
    if (p.startsWith('/friends') ||
        p.startsWith('/drafts') ||
        p.startsWith('/catchup')) {
      return '/conversations';
    }
    if (p.startsWith('/discover') || p.startsWith('/admin')) return '/app';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<ClientStore>();
    final cs = context.cs;
    final size = MediaQuery.sizeOf(context);
    final sc = screenClassOf(size);
    final target = NavTarget.parse(widget.location, store);

    if (store.authState != AuthState.loggedIn || !store.ready) {
      return Scaffold(
        backgroundColor: cs.surfaceContainerHigh,
        body: store.connection == LinkState.offline
            ? _Offline(onRetry: store.init)
            : const _Connecting(),
      );
    }

    final disconnected = store.connection != LinkState.connected;
    final sidebar = SidebarPanel(target: target);
    final rail = ServerRail(target: target);
    // The wrapper chain around the primary area — keybinds, share intents
    // and the voice PiP — applies identically to page content and to the
    // phone browsing surface, so the floating call card never disappears
    // while browsing servers and channels.
    Widget wrap(Widget child) => Provider<KeybindDispatcher>.value(
      value: _keybinds,
      child: ShareTargetReceiver(
        location: widget.location,
        child: VoiceOverlay(
          currentChannelId: target.channelId,
          child: child,
        ),
      ),
    );
    final content = wrap(widget.child);

    // Policy change review — port of the web client's `PolicyChangeModal`.
    // The server pushes `PolicyChange` events; we show the dialog once per
    // pending set and acknowledge on accept.
    if (store.policyChanges != null && store.policyChanges!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showPolicyChange(store);
      });
    }

    if (sc != ScreenClass.desktop) {
      final isPhone = sc == ScreenClass.phone;
      final path = relPath(widget.location);
      // Phone browsing state: with no channel open, the navigation surface —
      // the same rail + sidebar composition desktop uses — IS the screen,
      // rendered full-screen instead of hidden inside the drawer. One
      // navigation system across platforms: full-screen while browsing,
      // sliding in over the chat when a channel is open.
      final browsing =
          isPhone &&
          target.channelId == null &&
          (target.serverId != null || path == '/conversations');
      final showTabs = isPhone && _showPhoneTabs(path, target);
      final up = _upTargetFor(path);

      Widget navSurface() => Row(
        children: [
          rail,
          Expanded(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.md, Gap.md, Gap.md, 0),
                  child: Material(
                    color: cs.surfaceContainerHighest,
                    borderRadius: br(Radii.xxl),
                    child: InkWell(
                      borderRadius: br(Radii.xxl),
                      onTap: () {
                        _scaffold.currentState?.closeDrawer();
                        _openQuickSwitcher();
                      },
                      child: SizedBox(
                        height: 44,
                        child: Row(
                          children: [
                            const SizedBox(width: Gap.l),
                            Icon(
                              Icons.search,
                              size: 20,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: Gap.l),
                            Expanded(
                              child: Text(
                                tr('Where would you like to go?'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            ),
                            const SizedBox(width: Gap.l),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(child: sidebar),
              ],
            ),
          ),
        ],
      );
      return PopScope(
        canPop: up == null,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // An open drawer consumes the back press first — closing it is
          // the universal expectation, not navigating behind it.
          if (_scaffold.currentState?.isDrawerOpen ?? false) {
            _scaffold.currentState?.closeDrawer();
            return;
          }
          if (up != null) context.goPath(up);
        },
        child: Scaffold(
          key: _scaffold,
          backgroundColor: cs.surfaceContainerHigh,
          // The drawer is the navigation surface sliding in over content —
          // pointless while browsing, where that same surface already fills
          // the screen.
          drawer: browsing
              ? null
              : Drawer(
                  // Android's modal drawer sheet caps out at 360dp. Phones need the
                  // extra width fraction so the rail plus channel list remain usable
                  // on narrow screens; tablets use the standard drawer width.
                  width: isPhone ? size.width * 0.92 : 360,
                  backgroundColor: cs.surfaceContainerHigh,
                  child: SafeArea(child: navSurface()),
                ),
          drawerEnableOpenDragGesture: !browsing,
          bottomNavigationBar: showTabs
              ? NavigationBar(
                  selectedIndex: _phoneTabIndex(path, target),
                  onDestinationSelected: _openPhoneTab,
                  destinations: [
                    NavigationDestination(
                      icon: const Icon(Icons.groups_outlined),
                      selectedIcon: const Icon(Icons.groups),
                      label: tr('Communities'),
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.chat_bubble_outline),
                      selectedIcon: const Icon(Icons.chat_bubble),
                      label: tr('Conversations'),
                    ),
                    NavigationDestination(
                      icon: const Icon(Icons.home_outlined),
                      selectedIcon: const Icon(Icons.home),
                      label: tr('Overview'),
                    ),
                  ],
                )
              : null,
          floatingActionButton:
              isPhone && target.channelId == null && !browsing
              ? FloatingActionButton.small(
                  heroTag: 'quick-switcher',
                  tooltip: tr('Quick switch'),
                  onPressed: _openQuickSwitcher,
                  child: const Icon(Icons.search),
                )
              : null,
          body: SafeArea(
            child: Column(
              children: [
                const ImpersonationBanner(),
                Expanded(
                  child: browsing
                      ? wrap(navSurface())
                      : _DrawerContent(scaffold: _scaffold, child: content),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: disconnected
          ? cs.primaryContainer
          : cs.surfaceContainerHigh,
      body: SafeArea(
        child: Column(
          children: [
            if (disconnected)
              Container(
                width: double.infinity,
                color: cs.primaryContainer,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  store.connection == LinkState.offline
                      ? 'You are offline'
                      : 'Reconnecting…',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: cs.onPrimaryContainer,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const ImpersonationBanner(),
            Expanded(
              child: Row(
                children: [
                  rail,
                  if (!target.discover)
                    SizedBox(width: Layout.channelSidebarWidth, child: sidebar),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: const BorderRadius.horizontal(
                          left: Radius.circular(Radii.lg),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: content,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerContent extends StatelessWidget {
  const _DrawerContent({required this.scaffold, required this.child});
  final GlobalKey<ScaffoldState> scaffold;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Container(color: context.cs.surfaceContainerLow, child: child);
}

/// Post-login loading gate. The socket retries silently forever, so a bare
/// spinner here can strand the user when anything blocks the connection —
/// filtered networks, a server hiccup, a blackholed first connect with no
/// underlying timeout. After a grace period the screen escalates to an
/// explainer with a manual retry (which forces a fresh connect rather than
/// waiting out the backoff loop) and a sign-out escape, so there is no
/// point in the experience with no way forward.
class _Connecting extends StatefulWidget {
  const _Connecting();

  @visibleForTesting
  static const escalationDelay = Duration(seconds: 12);

  @override
  State<_Connecting> createState() => _ConnectingState();
}

class _ConnectingState extends State<_Connecting> {
  Timer? _timer;
  bool _escalated = false;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(_Connecting.escalationDelay, () {
      if (mounted) setState(() => _escalated = true);
    });
  }

  void _retry() {
    context.read<ClientStore>().reconnectRealtime();
    setState(() {
      _escalated = false;
      _arm();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_escalated) return const LoadingScreen();
    final cs = context.cs;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Wordmark(width: 140),
            const SizedBox(height: 24),
            Text(
              tr('Taking longer than expected…'),
              style: TextStyle(
                color: cs.onSurface,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'The realtime connection has not answered yet. Check your connection and try again.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: _retry, child: Text(tr('Try again'))),
            TextButton(
              onPressed: () => context.read<ClientStore>().logout(),
              child: Text(tr('Sign out')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Offline extends StatelessWidget {
  const _Offline({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Wordmark(width: 140),
        const SizedBox(height: 24),
        const Text("Can't reach the server."),
        const SizedBox(height: 12),
        FilledButton(onPressed: onRetry, child: Text(tr('Try again'))),
      ],
    ),
  );
}

/// Policy-change review dialog. Self-contained because the acknowledge
/// button's enabled state depends on the checkbox — showAppDialog's action
/// list is built once at construction, so a DlgAction there could never
/// re-enable (the original bug: Acknowledge stayed disabled forever).
class _PolicyChangeDialog extends StatefulWidget {
  const _PolicyChangeDialog({required this.store, required this.changes});
  final ClientStore store;
  final List<Json> changes;

  @override
  State<_PolicyChangeDialog> createState() => _PolicyChangeDialogState();
}

class _PolicyChangeDialogState extends State<_PolicyChangeDialog> {
  bool confirm = false;
  bool busy = false;

  Future<void> acknowledge() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.store.acknowledgePolicies();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      showSnack(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return AlertDialog(
      backgroundColor: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: br(Radii.xl)),
      title: Text(tr('Review policy changes')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Click on the items below to learn more about different changes!',
                ),
              ),
              const SizedBox(height: Gap.md),
              for (final change in widget.changes)
                InkWell(
                  onTap: () => openUrl(change['url'] as String? ?? ''),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                change['description'] as String? ?? '',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (change['effective_time'] != null)
                                Text(
                                  'Effective ${change['effective_time']}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Icon(Icons.open_in_new, size: 18),
                      ],
                    ),
                  ),
                ),
              CheckboxListTile(
                value: confirm,
                onChanged: busy
                    ? null
                    : (v) => setState(() => confirm = v ?? false),
                title: Text(tr("I've read and reviewed the changes.")),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
        FilledButton(
          onPressed: confirm && !busy ? acknowledge : null,
          child: Text(tr('Acknowledge')),
        ),
      ],
    );
  }
}
