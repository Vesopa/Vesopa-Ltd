/*
 * The new back office's own files, kept on the device (/v2/ only; owner,
 * 2026-12-10: "switch in milliseconds like I'm accessing an app that cached
 * everything").
 *
 * Registered by v2.js with scope /v2/. What it keeps, and nothing else:
 *   - versioned files (`?v=<hash>`, src/assets.js) and /assets/v2/*: from the
 *     device first; a new release has new addresses, so it is fetched anew;
 *   - the /v2/ page itself (the same frame for every /v2/ address, with no
 *     venue data in it): shown from the device at once, and refreshed in the
 *     background for next time.
 * Never kept: /api/* (figures, sales, anything a person can see), the live
 * socket, anything that is not a GET, and other sites.
 */
'use strict';

const VERSION = '2026-12-10.1';
const CACHE = `vesopa-v2-${VERSION}`;
const SHELL = '/v2/__shell';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter((k) => k.startsWith('vesopa-v2-') && k !== CACHE).map((k) => caches.delete(k)));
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

async function shell(request) {
  const cache = await caches.open(CACHE);
  const hit = await cache.match(SHELL);
  const fresh = fetch(request).then((res) => {
    if (keepable(res) && (res.headers.get('content-type') || '').includes('text/html')) {
      cache.put(SHELL, res.clone()).catch(() => {});
    }
    return res;
  });
  if (hit) {
    fresh.catch(() => {});
    return hit;
  }
  return fresh;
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
