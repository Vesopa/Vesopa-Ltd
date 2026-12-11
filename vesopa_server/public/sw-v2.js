/*
 * The new back office's own files, kept on the device (/v2/ only; owner,
 * 2026-12-10: "switch in milliseconds like I'm accessing an app that cached
 * everything").
 *
 * Registered by v2.js with scope /v2/. What it keeps, and nothing else:
 *   - versioned files (`?v=<hash>`, src/assets.js) and /assets/v2/*: from the
 *     device first; a new release has new addresses, so it is fetched anew;
 *   - a copy of the /v2/ page itself, used ONLY when the network fails or the
 *     server takes longer than 6 s. The page always comes from the server
 *     first, because it is the page that names the current files.
 *
 * 2026-12-10, second version: the first one answered page loads from its copy
 * and refreshed it behind the scenes, so a phone kept running the release
 * before last (the owner's receipt fix was live and the phone still showed
 * the old receipt window). Never again: the page is network-first, and the old
 * worker's caches are deleted the moment this one takes over. (A page this
 * worker finds open reloads itself when it takes over: v2.js, controllerchange.)
 *
 * Never kept: /api/* (figures, sales, anything a person can see), the live
 * socket, anything that is not a GET, and other sites.
 */
'use strict';

const VERSION = '2026-12-11.22';
const CACHE = `vesopa-v2-${VERSION}`;
const SHELL = '/v2/__shell';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    const old = keys.filter((k) => k.startsWith('vesopa-v2-') && k !== CACHE);
    await Promise.all(old.map((k) => caches.delete(k)));
    await self.clients.claim();
  })());
});

const keepable = (res) => res && res.ok && res.type === 'basic';

async function fromDeviceFirst(request) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(request);
  if (hit) return hit;
  const res = await fetch(request);
  if (keepable(res)) cache.put(request, res.clone()).catch(() => {});
  return res;
}

/** The /v2/ page: from the server, always; the saved copy only when the server cannot be reached in 6 s. */
async function shell(request) {
  const cache = await caches.open(CACHE);
  const network = fetch(request).then((res) => {
    if (keepable(res) && (res.headers.get('content-type') || '').includes('text/html')) {
      cache.put(SHELL, res.clone()).catch(() => {});
    }
    return res;
  });
  const late = new Promise((resolve) => setTimeout(resolve, 6000, null));
  try {
    const first = await Promise.race([network, late]);
    // A server error (502 while the back office restarts for a release, 500,
    // 503) is not a page: the saved copy opens, and the page itself says it is
    // reconnecting (owner's screenshot, 2026-12-11: "This shouldn't happen").
    if (first && !(first.status >= 500)) return first;
  } catch {
    // Offline: the saved copy, below.
  }
  const saved = await cache.match(SHELL);
  return saved || network;
}

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (url.pathname.startsWith('/api/') || url.pathname.startsWith('/ws')) return;

  if (request.mode === 'navigate') {
    if (/^\/v2(\/|$)/.test(url.pathname)) event.respondWith(shell(request));
    return;
  }
  if (url.searchParams.has('v') || url.pathname.startsWith('/assets/v2/')) {
    event.respondWith(fromDeviceFirst(request));
  }
});

// ---- Notifications (src/bo_push.js): refunds, offline tills, orders, the day's total ----

self.addEventListener('push', (event) => {
  let msg = {};
  try { msg = event.data ? event.data.json() : {}; } catch { msg = { title: event.data ? event.data.text() : 'Vesopa' }; }
  event.waitUntil(self.registration.showNotification(msg.title || 'Vesopa', {
    body: msg.body || '',
    tag: msg.tag || undefined,
    renotify: !!msg.tag,
    icon: '/assets/v2/icon-192.png',
    badge: '/assets/v2/badge-96.png',
    data: { url: typeof msg.url === 'string' && msg.url.startsWith('/v2') ? msg.url : '/v2/' },
  }));
});

// A tap opens the page it is about: in a /v2/ window already open, or a new one.
self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = (event.notification.data && event.notification.data.url) || '/v2/';
  event.waitUntil((async () => {
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const open = wins.find((c) => /\/v2(\/|$)/.test(new URL(c.url).pathname));
    if (open) {
      // The page changes view itself (v2.js), no reload.
      open.postMessage({ type: 'vesopa:open', url });
      await open.focus();
      return;
    }
    await self.clients.openWindow(url);
  })());
});
