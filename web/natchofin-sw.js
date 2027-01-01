// Service worker de Natchofin : notifications des demandes HolyArrs.
// Remplace celui de Flutter (déprécié, il se désinscrivait à chaque chargement).
'use strict';

const RELAY = '/api/v1/natchofin-notif';

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('push', (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch (_) {
    data = { body: event.data ? event.data.text() : '' };
  }
  const options = {
    body: data.body || '',
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    tag: data.tag,
    renotify: Boolean(data.tag),
    data,
  };
  if (data.image) options.image = data.image;
  if (data.ask && data.approve && data.refuse) {
    options.actions = [
      { action: 'approve', title: 'Approuver' },
      { action: 'refuse', title: 'Refuser' },
    ];
  }
  event.waitUntil(self.registration.showNotification(data.title || 'Natchofin', options));
});

async function act(data, action) {
  let message;
  try {
    const res = await fetch(`${RELAY}/action`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ ask: data.ask, action, exp: data.exp, sig: data[action] }),
    });
    message = (await res.json()).message;
  } catch (_) {
    message = null;
  }
  await self.registration.showNotification(data.name || 'Natchofin', {
    body: message || 'Impossible de joindre le serveur, ouvrez la demande.',
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    tag: data.tag,
    data: { url: data.url },
  });
}

async function open(url) {
  const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  for (const client of all) {
    if (client.url === url && 'focus' in client) return client.focus();
  }
  return self.clients.openWindow(url);
}

self.addEventListener('notificationclick', (event) => {
  const data = event.notification.data || {};
  event.notification.close();
  if (event.action === 'approve' || event.action === 'refuse') {
    event.waitUntil(act(data, event.action));
    return;
  }
  if (data.url) event.waitUntil(open(data.url));
});
