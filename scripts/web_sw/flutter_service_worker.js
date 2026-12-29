'use strict';

// Offline support for Warmer. scripts/make_web_sw.py copies this file into the build.
//
// Nothing is downloaded on install. Once the game is on screen, the page (register.js) sends the
// list of files it loaded, and this worker keeps those: the one engine variant this browser uses,
// and today's puzzle. The files come from the browser's HTTP cache, so this costs almost nothing.
//
// A new version waits until the page has started before it takes over. Otherwise a page could get
// half of its files from one build and half from the next.

const VERSION = '__VERSION__'; // a hash of the build, so every deploy is a new version
const APP_CACHE = 'warmer-app-' + VERSION;
const PUZZLE_CACHE = 'warmer-payloads';
const PUZZLE_ORIGIN = 'https://gaurav-gandhi-2411.github.io';

// Needed offline but not in the page's own list: the page itself, and the files loaded by the
// database worker.
const ALWAYS = ['/index.html', '/manifest.json', '/sqflite_sw.js', '/sqlite3.wasm'];

self.addEventListener('install', () => {
  // No skipWaiting: see above. A first visit has no older version, so it activates at once.
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const name of await caches.keys()) {
      if (name !== APP_CACHE && name !== PUZZLE_CACHE) await caches.delete(name);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('message', (event) => {
  if (!event.data || event.data.type !== 'loaded') return;
  event.waitUntil((async () => {
    await Promise.allSettled([keepApp(event.data.urls), keepPuzzles(event.data.urls)]);
    await self.skipWaiting();
  })());
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin === PUZZLE_ORIGIN) {
    if (isToday(url)) event.respondWith(puzzle(req));
  } else if (url.origin === self.location.origin) {
    event.respondWith(req.mode === 'navigate' ? page(req) : appFile(req));
  }
});

/** Keep the app files in [urls]. All or nothing, so the cache never mixes two builds. */
async function keepApp(urls) {
  const paths = new Set(ALWAYS);
  for (const u of urls.map((x) => new URL(x))) {
    if (u.origin === self.location.origin && !u.pathname.endsWith('service_worker.js')) paths.add(u.pathname);
  }
  const cache = await caches.open(APP_CACHE);
  const have = new Set((await cache.keys()).map((r) => new URL(r.url).pathname));
  const files = await Promise.all([...paths].filter((p) => !have.has(p)).map(async (p) => {
    const resp = await fetch(p, { cache: 'no-cache' }); // ask the server if the copy is current
    if (!resp.ok) throw new Error(p + ' ' + resp.status);
    return [p, resp];
  }));
  await Promise.all(files.map(([p, resp]) => cache.put(p, resp)));
}

/** The daily puzzle for a date that is "today" somewhere in the world. */
function isToday(url) {
  const m = url.pathname.match(/\/(?:en|hi-en)\/(\d{4}-\d{2}-\d{2})\.json\.gz$/);
  return m !== null && Math.abs(Date.parse(m[1] + 'T12:00:00Z') - Date.now()) < 36 * 3600 * 1000;
}

async function keepPuzzles(urls) {
  const today = urls.map((x) => new URL(x)).filter((u) => u.origin === PUZZLE_ORIGIN && isToday(u));
  const cache = await caches.open(PUZZLE_CACHE);
  for (const u of today) {
    if (await cache.match(u.href)) continue;
    const resp = await fetch(u.href);
    if (resp.ok) await cache.put(u.href, resp);
  }
  await dropOldPuzzles(cache);
}

async function dropOldPuzzles(cache) {
  for (const req of await cache.keys()) {
    if (!isToday(new URL(req.url))) await cache.delete(req);
  }
}

/** Saved copy first; anything not saved comes from the network. */
async function appFile(req) {
  const cache = await caches.open(APP_CACHE);
  return (await cache.match(req, { ignoreSearch: true })) || fetch(req);
}

/** Network first, so a deploy is seen on the next visit. Offline, every page is index.html. */
async function page(req) {
  try {
    return await fetch(req);
  } catch (err) {
    const cache = await caches.open(APP_CACHE);
    const saved = await cache.match('/index.html');
    if (saved) return saved;
    throw err;
  }
}

/** Network first; the saved copy is for playing offline. */
async function puzzle(req) {
  const cache = await caches.open(PUZZLE_CACHE);
  try {
    const resp = await fetch(req);
    if (resp.ok) {
      await cache.put(req, resp.clone());
      await dropOldPuzzles(cache);
    }
    return resp;
  } catch (err) {
    const saved = await cache.match(req);
    if (saved) return saved;
    throw err;
  }
}
