import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

String _b64url(ByteBuffer buf) =>
    base64Url.encode(buf.asUint8List()).replaceAll('=', '');

Uint8List _fromB64url(String v) {
  final s = v.replaceAll('-', '+').replaceAll('_', '/');
  return base64.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));
}

/// Scope used by the account-specific push worker.
///
/// The identity is in the path rather than a query because Safari does not
/// retain query strings in service-worker scopes. `hostKey` is URI-encoded so
/// custom instance host names cannot introduce extra path segments.
String registrationScope(String hostKey, String userId) {
  final encodedHost = Uri.encodeComponent(hostKey);
  return '${web.window.location.origin}/push_sw.js@$encodedHost~$userId/';
}

String get _scriptUrl => '${web.window.location.origin}/push_sw.js';

Future<bool> requestPermission() async {
  final res = await web.Notification.requestPermission().toDart;
  return res.toDart == 'granted';
}

Future<void> _waitUntilActivated(web.ServiceWorkerRegistration reg) async {
  if (reg.active != null) return;
  for (var i = 0; i < 200; i++) {
    final worker = reg.installing ?? reg.waiting;
    if (reg.active != null || worker?.state == 'activated') return;
    if (worker?.state == 'redundant') {
      throw StateError('Push worker became redundant while activating');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw StateError('Timed out waiting for the push worker to activate');
}

/// Registers the account's push service worker and subscribes with the
/// instance VAPID key. A user can have identical user ids on different
/// instances, so both host and user are part of the browser registration.
Future<Map<String, String>?> subscribe(
  String vapidKey,
  String hostKey,
  String userId,
) async {
  final sw = web.window.navigator.serviceWorker;
  final reg = await sw
      .register(
        _scriptUrl.toJS,
        web.RegistrationOptions(
          scope: registrationScope(hostKey, userId),
          type: 'classic',
        ),
      )
      .toDart;
  await _waitUntilActivated(reg);

  var sub = await reg.pushManager.getSubscription().toDart;
  final wanted = _fromB64url(vapidKey);
  if (sub != null) {
    final key = sub.options.applicationServerKey;
    final have = key == null ? null : _b64url(key.toDart);
    if (have != _b64url(wanted.buffer)) {
      await sub.unsubscribe().toDart;
      sub = null;
    }
  }
  sub ??= await reg.pushManager
      .subscribe(
        web.PushSubscriptionOptionsInit(
          userVisibleOnly: true,
          applicationServerKey: wanted.toJS,
        ),
      )
      .toDart;

  final p256dh = sub.getKey('p256dh');
  final auth = sub.getKey('auth');
  return {
    'endpoint': sub.endpoint,
    'p256dh': p256dh == null ? '' : _b64url(p256dh.toDart),
    'auth': auth == null ? '' : _b64url(auth.toDart),
  };
}

/// Deactivates the browser subscription and removes the account-scoped worker.
Future<void> unsubscribe(String hostKey, String userId) async {
  final sw = web.window.navigator.serviceWorker;
  final reg = await sw
      .getRegistration(registrationScope(hostKey, userId))
      .toDart;
  final sub = await reg?.pushManager.getSubscription().toDart;
  await sub?.unsubscribe().toDart;
  await reg?.unregister().toDart;
}

/// DawnChat originally used one root-scoped push worker. Drop only that
/// worker's push subscription; never unregister an application/cache worker.
Future<void> unsubscribeLegacyRootWorker() async {
  final reg = await web.window.navigator.serviceWorker.getRegistration().toDart;
  if (reg == null) return;
  final script = reg.active?.scriptURL ??
      reg.waiting?.scriptURL ??
      reg.installing?.scriptURL ??
      '';
  if (!script.endsWith('/push_sw.js')) return;
  final sub = await reg.pushManager.getSubscription().toDart;
  await sub?.unsubscribe().toDart;
}

/// Removes workers belonging to accounts that are no longer remembered and
/// refreshes workers for remembered accounts. [validScopes] must contain exact
/// values returned by [registrationScope].
Future<void> pruneRegistrations(Set<String> validScopes) async {
  final registrations = await web.window.navigator.serviceWorker
      .getRegistrations()
      .toDart;
  for (final reg in registrations.toDart) {
    if (!reg.scope.contains('/push_sw.js@')) continue;
    try {
      if (validScopes.contains(reg.scope)) {
        await reg.update().toDart;
      } else {
        final sub = await reg.pushManager.getSubscription().toDart;
        await sub?.unsubscribe().toDart;
        await reg.unregister().toDart;
      }
    } catch (_) {
      // A browser may reject an update/unregister while a worker is migrating;
      // startup cleanup is best-effort and must not block login.
    }
  }
}

void showLocal(String title, String body) {
  if (web.Notification.permission == 'granted') {
    web.Notification(title, web.NotificationOptions(body: body));
  }
}
