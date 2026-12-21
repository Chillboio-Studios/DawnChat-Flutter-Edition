import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:provider/provider.dart';
import 'package:tray_manager/tray_manager.dart'
    show
        ContextMenuTrigger,
        ImageAsset,
        Menu,
        MenuItem,
        MenuItemClickedEvent,
        MenuItemType,
        TrayIcon,
        TrayIconClickedEvent;
import 'package:window_manager/window_manager.dart';

import '../api/client_store.dart';
import '../state/settings_store.dart';
import 'discord_rpc.dart';

bool get isDesktop =>
    !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

/// Window frame, tray and close-to-tray behaviour for the desktop apps.
class DesktopIntegration with WindowListener {
  DesktopIntegration._(this.settings);
  final SettingsStore settings;
  final DiscordRpcController _discordRpc = DiscordRpcController();

  /// Kept for the process lifetime: a garbage-collected wrapper releases
  /// the native handle and the icon disappears with it.
  TrayIcon? _trayIcon;
  static DesktopIntegration? _instance;
  bool _deferredInitialized = false;

  /// URIs forwarded by second-instance launches. Desktop deep links arrive
  /// as plain process arguments; the primary instance re-emits them here so
  /// the app root can route them exactly like app_links warm-start events.
  /// Broadcast and never closed: it lives for the process lifetime either way.
  static final StreamController<Uri> forwardedLinks =
      StreamController<Uri>.broadcast();

  /// Extracts link-looking arguments from a second instance's argv.
  static Iterable<Uri> linksFromArguments(List<String> arguments) sync* {
    for (final arg in arguments) {
      final uri = Uri.tryParse(arg);
      if (uri == null) continue;
      final scheme = uri.scheme.toLowerCase();
      if ((scheme == 'https' || scheme == 'http' || scheme == 'dawnchat') &&
          uri.hasAuthority) {
        yield uri;
      }
    }
  }

  static Future<void> init(
    SettingsStore settings, {
    required bool launchedAtStartup,
    List<String> arguments = const [],
  }) async {
    if (!isDesktop) return;

    // nativeapi owns the cross-platform mutex/IPC pair. A second process has
    // already notified the primary by the time this returns false, so exiting
    // here leaves the existing app as the only DawnChat window.
    final primary = nativeapi.Application.instance.requestSingleInstanceLock(
      'com.dawnchat.DawnChat',
      arguments,
    );
    if (!primary) exit(0);

    await windowManager.ensureInitialized();
    final d = _instance = DesktopIntegration._(settings);
    nativeapi.Application.instance.addListener((event) async {
      if (event is nativeapi.ApplicationSecondInstanceEvent) {
        await d._show();
        for (final uri in linksFromArguments(event.arguments)) {
          forwardedLinks.add(uri);
        }
      }
    });

    final options = WindowOptions(
      size: const Size(1280, 800),
      minimumSize: const Size(360, 480),
      title: 'DawnChat',
      titleBarStyle: settings.customFrame
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      if (launchedAtStartup && settings.startMinimisedToTray) {
        await windowManager.hide();
      } else {
        await windowManager.show();
        await windowManager.focus();
      }
    });
    await windowManager.setPreventClose(true);
    windowManager.addListener(d);
  }

  /// Finishes non-critical desktop setup (system tray icon/menu and Discord
  /// Rich Presence) after the first Flutter frame so cold startup isn't
  /// blocked waiting on tray asset loading or IPC probes.
  static void initDeferred() {
    if (!isDesktop) return;
    final d = _instance;
    if (d == null || d._deferredInitialized) return;
    d._deferredInitialized = true;

    try {
      final tray = TrayIcon.create();
      if (tray != null) {
        d._trayIcon = tray;
        tray.icon = ImageAsset.fromAsset(
          Platform.isWindows
              ? 'assets/branding/icon.ico'
              : 'assets/branding/android-chrome-192x192.png',
        );
        if (!Platform.isLinux) tray.setTooltip('DawnChat');
        final menu = Menu.create();
        if (menu != null) {
          final showItem = MenuItem.createWithLabelAndType(
            'Open DawnChat',
            MenuItemType.normal,
          );
          showItem?.addListener((event) {
            if (event is MenuItemClickedEvent) d._show();
          });
          if (showItem != null) menu.addItem(showItem);
          menu.addSeparator();
          final quitItem = MenuItem.createWithLabelAndType(
            'Quit',
            MenuItemType.normal,
          );
          quitItem?.addListener((event) async {
            if (event is MenuItemClickedEvent) {
              await d._discordRpc.dispose();
              await windowManager.setPreventClose(false);
              d._trayIcon?.dispose();
              await windowManager.destroy();
            }
          });
          if (quitItem != null) menu.addItem(quitItem);
          tray.setContextMenu(menu);
          tray.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
        }
        tray.addListener((event) {
          if (event is TrayIconClickedEvent) d._show();
        });
        tray.setVisible(true);
      }
    } catch (e) {
      debugPrint('Tray unavailable: $e');
    }
    d.settings.addListener(d._onSettings);
    d._discordRpc.sync(d.settings.discordRpc);
  }

  /// Mirrors unread state onto the taskbar/dock icon. Mentions produce their
  /// numeric total; otherwise the number of unread channels is shown. An empty
  /// label clears the overlay on Windows, the Unity launcher count on Linux,
  /// and the dock badge on macOS.
  static void bindUnreadBadges(ClientStore store) {
    if (!isDesktop) return;
    int? last;
    void update() {
      final mentions = store.unreadMentionCount;
      final count = mentions > 0 ? mentions : store.unreadChannelCount;
      if (count == last) return;
      last = count;
      nativeapi.Application.instance.setBadgeLabel(
        count == 0 ? '' : count.toString(),
      );
    }

    store.addListener(update);
    update();
  }

  bool? _lastFrame;
  void _onSettings() {
    _discordRpc.sync(settings.discordRpc);
    final frame = settings.customFrame;
    if (_lastFrame == frame) return;
    _lastFrame = frame;
    windowManager.setTitleBarStyle(
      frame ? TitleBarStyle.hidden : TitleBarStyle.normal,
    );
  }

  @override
  void onWindowClose() async {
    if (settings.minimiseToTray) {
      await windowManager.hide();
    } else {
      await _discordRpc.dispose();
      await windowManager.setPreventClose(false);
      await windowManager.close();
    }
  }

  Future<void> _show() async {
    await windowManager.show();
    await windowManager.focus();
  }
}

/// Custom window titlebar shown when the desktop "Custom window frame" setting is on.
class Titlebar extends StatelessWidget {
  const Titlebar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return child;
    final custom = context.select<SettingsStore, bool>((s) => s.customFrame);
    if (!custom) return child;
    final cs = Theme.of(context).colorScheme;
    // macOS keeps the native traffic-light controls inside a hidden title
    // bar (the same configuration Electron uses, with lights inset at 8,8).
    // Reserve their width and do not draw the Windows/Linux caption buttons,
    // otherwise close/minimise/zoom are duplicated and the title overlaps the
    // native controls. This is compile-only verified on the Windows dev host.
    final macLights = Platform.isMacOS;
    return Column(
      children: [
        Material(
          color: cs.surfaceContainerHigh,
          child: SizedBox(
            height: 32,
            child: Row(
              children: [
                Expanded(
                  child: DragToMoveArea(
                    child: Padding(
                      padding: EdgeInsets.only(left: macLights ? 78 : 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'DawnChat',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (!macLights) ...[
                  _Btn(Icons.remove, () => windowManager.minimize()),
                  _Btn(
                    Icons.crop_square,
                    () async => (await windowManager.isMaximized())
                        ? windowManager.unmaximize()
                        : windowManager.maximize(),
                  ),
                  _Btn(Icons.close, () => windowManager.close(), danger: true),
                ],
              ],
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn(this.icon, this.onTap, {this.danger = false});
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      hoverColor: danger ? cs.error : cs.surfaceContainerHighest,
      onTap: onTap,
      child: SizedBox(
        width: 46,
        height: 32,
        child: Icon(icon, size: 16, color: cs.onSurfaceVariant),
      ),
    );
  }
}
