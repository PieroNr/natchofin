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

// iOS ouvre l'appli installée sur son accueil sans suivre l'adresse demandée :
// la destination est notée ici, et index.html la suit au lancement ou au retour
// au premier plan.
const PENDING_CACHE = 'natchofin-pending';
const PENDING_KEY = '/__natchofin-pending-open';

async function open(url) {
  const target = new URL(url, self.location.origin).href;
  const cache = await caches.open(PENDING_CACHE);
  await cache.put(PENDING_KEY, new Response(JSON.stringify({ url: target, at: Date.now() })));
  const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  for (const client of all) {
    try {
      if ('navigate' in client) {
        await cache.delete(PENDING_KEY);
        await client.navigate(target);
        if ('focus' in client) await client.focus();
        return;
      }
    } catch (_) {
      // Fenêtre non contrôlée : la destination notée prendra le relais.
      await cache.put(PENDING_KEY, new Response(JSON.stringify({ url: target, at: Date.now() })));
    }
  }
  return self.clients.openWindow(target);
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
