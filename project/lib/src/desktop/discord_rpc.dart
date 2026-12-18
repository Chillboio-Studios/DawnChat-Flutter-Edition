import 'dart:async';

import 'package:dart_discord_presence/dart_discord_presence.dart';

/// Discord Rich Presence lifecycle for the desktop shell.
///
/// This intentionally uses the same Discord application id and activity shape
/// as the upstream Electron shell. The local IPC server is only available
/// while Discord is running, so failed connects are retried periodically while
/// the user setting remains enabled.
class DiscordRpcController {
  static const _clientId = '872068124005007420';
  static const _retryDelay = Duration(seconds: 10);

  DiscordRPC? _rpc;
  StreamSubscription<dynamic>? _disconnectSub;
  Timer? _retry;
  bool _connecting = false;
  bool _enabled = false;
  int _generation = 0;

  void sync(bool enabled) {
    if (enabled == _enabled &&
        (enabled ? _retry != null : _retry == null)) {
      return;
    }
    _enabled = enabled;
    if (enabled) {
      _retry ??= Timer.periodic(_retryDelay, (_) => unawaited(_connect()));
      unawaited(_connect());
    } else {
      _generation++;
      _retry?.cancel();
      _retry = null;
      unawaited(_disposeCurrent());
    }
  }

  Future<void> _connect() async {
    if (!_enabled || _connecting || _rpc?.isConnected == true) return;
    if (!DiscordRPC.isAvailable) return;
    _connecting = true;
    final generation = _generation;
    final rpc = DiscordRPC();
    try {
      await rpc.initialize(_clientId);
      await rpc.setPresence(
        DiscordPresence(
          state: 'chat.dawn-chat.com',
          details: 'Chatting with others',
          largeAsset: DiscordAsset.fromKey('qr', text: 'Join DawnChat!'),
          buttons: const [
            DiscordButton(
              label: 'Join DawnChat',
              url: 'https://chat.dawn-chat.com/',
            ),
          ],
        ),
      );
      if (!_enabled || generation != _generation) {
        await rpc.dispose();
        return;
      }
      final old = _rpc;
      _rpc = rpc;
      unawaited(_disconnectSub?.cancel());
      _disconnectSub = null;
      if (old != null) unawaited(old.dispose());
      // The subscription handle is retained so a controller dispose does
      // not leak it on the stream for the lifetime of the process.
      _disconnectSub = rpc.onDisconnected.listen((_) {
        if (identical(_rpc, rpc)) _rpc = null;
        unawaited(rpc.dispose());
      });
    } catch (_) {
      // Discord is not running or its IPC endpoint is not ready yet. The
      // periodic timer is the upstream-compatible reconnect mechanism.
      unawaited(rpc.dispose());
    } finally {
      _connecting = false;
    }
  }

  Future<void> _disposeCurrent() async {
    final rpc = _rpc;
    _rpc = null;
    if (rpc == null) return;
    try {
      await rpc.clearPresence();
    } catch (_) {}
    try {
      await rpc.dispose();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _enabled = false;
    _generation++;
    _retry?.cancel();
    _retry = null;
    await _disconnectSub?.cancel();
    _disconnectSub = null;
    await _disposeCurrent();
  }
}
