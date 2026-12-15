self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

// Workers are registered at push_sw.js@<hostKey>~<userId>/ (the scope-in-path
// form Safari preserves). Push payloads do not include the receiver account,
// so the worker stamps its own identity onto the click URL. Existing pushd
// servers therefore do not need a payload format migration.
function scopeIdentity() {
  const match = /push_sw\.js@([^/~]+)~([^/]+)\//.exec(self.registration.scope);
  if (!match) return {};
  let hostKey = 'default';
  try {
    hostKey = decodeURIComponent(match[1]);
  } catch (_) {}
  return { hostKey, userId: match[2] };
}

function urlWithIdentity(rawUrl, identity) {
  if (!identity.userId) return rawUrl;
  try {
    const url = new URL(rawUrl, self.location.origin);
    const fragment = url.hash.replace(/^#/, '');
    const parts = fragment
      ? fragment.split('&').filter((part) => (
          part && !part.startsWith('uid=') && !part.startsWith('host=')
        ))
      : [];
    parts.push(`uid=${encodeURIComponent(identity.userId)}`);
    parts.push(`host=${encodeURIComponent(identity.hostKey || 'default')}`);
    url.hash = parts.join('&');
    return url.href;
  } catch (_) {
    return rawUrl;
  }
}

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const data = event.notification.data;
  const url = typeof data === 'string' ? data : data && data.url;
  if (url) event.waitUntil(self.clients.openWindow(url));
});

self.addEventListener('push', (event) => {
  if (!event.data) return;
  let n;
  try {
    n = JSON.parse(event.data.text());
  } catch (_) {
    return;
  }

  if (!n.title) {
    if (n.channel) {
      n.title = n.channel.channel_type === 'DirectMessage'
        ? (n.author || 'DawnChat')
        : `${n.author} in ${n.channel.name}`;
    } else {
      n.title = 'DawnChat';
    }
  }
  n.url ||= self.registration.scope;

  const identity = scopeIdentity();
  event.waitUntil(
    self.registration.showNotification(n.title || 'DawnChat', {
      icon: n.icon,
      body: n.body,
      data: {
        url: urlWithIdentity(n.url, identity),
        userId: identity.userId,
        hostKey: identity.hostKey,
      },
    }),
  );
});
