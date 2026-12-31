'use strict';

// Offline support for Warmer. scripts/make_web_sw.py copies this file into the build.
//
// Nothing is downloaded on install. Once the game is on screen, the page (register.js) sends the
// list of files it loaded, and this worker keeps those: the one engine variant this browser uses,
// and today's puzzle. The files come from the browser's HTTP cache, so this costs almost nothing.
//
// A page must never run half of one build and half of the next, so:
// - A new version takes over only after it has saved all its files.
// - A cache is used only once it is complete (COMPLETE is written last). Until then files come from
//   the network, and the previous version's copy stays for playing offline.

const VERSION = '__VERSION__'; // a hash of the build, so every deploy is a new version
const BUILD_FILES = new Set(__FILES__); // every file in this build
const APP_CACHE = 'warmer-app-' + VERSION;
const PUZZLE_CACHE = 'warmer-payloads';
const PUZZLE_ORIGIN = 'https://gaurav-gandhi-2411.github.io';
const COMPLETE = '/__complete';

// Needed offline but not in the page's own list: the page itself, and the files loaded by the
// database worker.
const ALWAYS = ['/index.html', '/manifest.json', '/sqflite_sw.js', '/sqlite3.wasm'];

self.addEventListener('install', () => {
  // No skipWaiting: see above. A first visit has no older version, so it activates at once.
});

self.addEventListener('activate', (event) => {
  event.waitUntil(dropOldApps().then(() => self.clients.claim()));
});

let saving = Promise.resolve(); // one save at a time, even with two tabs open

self.addEventListener('message', (event) => {
  if (!event.data || event.data.type !== 'loaded') return;
  const { urls } = event.data;
  const app = saving.then(() => keepApp(urls)).then(() => self.skipWaiting());
  saving = app.catch((err) => console.log('Offline copy not saved, will retry next visit:', err.message));
  event.waitUntil(Promise.allSettled([saving, keepPuzzles(urls)]));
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

/** Keep the app files in [urls]. Throws, and changes nothing, unless every file arrives whole. */
async function keepApp(urls) {
  const paths = new Set(ALWAYS);
  for (const u of urls.map((x) => new URL(x))) {
    if (u.origin === self.location.origin && !u.pathname.endsWith('service_worker.js')) paths.add(u.pathname);
  }
  const cache = await caches.open(APP_CACHE);
  const complete = await isComplete(APP_CACHE);
  if (!complete) {
    for (const old of await cache.keys()) await cache.delete(old); // left by an interrupted save
  }
  const have = new Set((await cache.keys()).map((r) => new URL(r.url).pathname));
  // During an update the list comes from the old build, and may name files this one dropped.
  const wanted = [...paths].filter((p) => !have.has(p) && BUILD_FILES.has(decodeURIComponent(p)));
  if (!wanted.length) return;
  const files = await Promise.all(wanted.map(async (p) => {
    const resp = await fetch(p, { cache: 'no-cache' }); // ask the server if the copy is current
    if (!resp.ok) throw new Error(p + ' ' + resp.status);
    await resp.clone().arrayBuffer(); // throws if the download is cut short
    // Cloudflare Pages redirects /index.html to /. A browser refuses a redirected answer for a page.
    return [p, resp.redirected ? new Response(resp.body, resp) : resp];
  }));
  // Another build may have been deployed since this worker was installed.
  const live = await (await fetch('/flutter_service_worker.js', { cache: 'no-cache' })).text();
  if (!live.includes(VERSION)) throw new Error('the server has another build');
  await Promise.all(files.map(([p, resp]) => cache.put(p, resp)));
  if (complete) return; // and leave other caches alone: a newer version may be filling its own
  await cache.put(COMPLETE, new Response(''));
  await dropOldApps();
}

/** Older workers used other names, and took over only after saving every file. */
async function isComplete(name) {
  if (!name.startsWith('warmer-app-')) return true;
  return (await (await caches.open(name)).match(COMPLETE)) !== undefined;
}

/** Delete other versions' files, once this version can work offline without them. */
async function dropOldApps() {
  if (!await isComplete(APP_CACHE)) return;
  for (const name of await caches.keys()) {
    if (name !== APP_CACHE && name !== PUZZLE_CACHE) await caches.delete(name);
  }
}

/** The file from the first complete copy of the app: this version's, or else the previous one's. */
async function savedAnyVersion(req) {
  for (const name of [APP_CACHE, ...await caches.keys()]) {
    if (name === PUZZLE_CACHE || !await isComplete(name)) continue;
    return (await caches.open(name)).match(req, { ignoreSearch: true });
  }
  return undefined;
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
  if (await isComplete(APP_CACHE)) {
    const saved = await (await caches.open(APP_CACHE)).match(req, { ignoreSearch: true });
    if (saved) return saved;
  }
  return networkFirst(req, req);
}

/** Network first, so a deploy is seen on the next visit. Offline, every page is index.html. */
function page(req) {
  return networkFirst(req, '/index.html');
}

async function networkFirst(req, savedAs) {
  try {
    return await fetch(req);
  } catch (err) {
    const saved = await savedAnyVersion(savedAs);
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
