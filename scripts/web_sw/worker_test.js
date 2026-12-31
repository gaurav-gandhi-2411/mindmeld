// Runs the service worker against a fake server and fake browser caches: node worker_test.js
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const SITE = 'https://game.test';
const SOURCE = fs.readFileSync(path.join(__dirname, 'flutter_service_worker.js'), 'utf8');
const FILES = ['/index.html', '/manifest.json', '/sqflite_sw.js', '/sqlite3.wasm', '/main.dart.wasm'];
const pathOf = (r) => new URL(typeof r === 'string' ? r : r.url, SITE).pathname;

/** One browser and one server. `net.files` maps a path to its text, 'CUT' or a status number. */
function setUp() {
  const stores = new Map();
  const net = { files: {}, down: false };
  net.deploy = (build) => {
    net.files = Object.fromEntries(FILES.map((f) => [f, build + f]));
    net.files['/flutter_service_worker.js'] = `const VERSION = '${build}';`;
  };
  const open = (name) => {
    if (!stores.has(name)) stores.set(name, new Map());
    const m = stores.get(name);
    return {
      match: async (r) => m.get(pathOf(r))?.clone(),
      put: async (r, resp) => { m.set(pathOf(r), resp); },
      keys: async () => [...m.keys()].map((p) => ({ url: SITE + p })),
      delete: async (r) => m.delete(pathOf(r)),
    };
  };
  const caches = {
    open: async (name) => open(name),
    keys: async () => [...stores.keys()],
    delete: async (name) => stores.delete(name),
  };
  const fetch = async (r) => {
    if (net.down) throw new TypeError('offline');
    const f = net.files[pathOf(r)] ?? 404;
    if (typeof f === 'number') return new Response('', { status: f });
    if (f !== 'CUT') {
      const resp = new Response(f);
      if (net.redirects?.includes(pathOf(r))) Object.defineProperty(resp, 'redirected', { value: true });
      return resp;
    }
    return new Response(new ReadableStream({ start: (c) => c.error(new TypeError('cut')) }));
  };

  /** Start the worker of one build. */
  const worker = (build) => {
    const on = {};
    const self = {
      location: new URL(SITE), clients: { claim: async () => {} }, skipped: false,
      skipWaiting: async () => { self.skipped = true; },
      addEventListener: (type, f) => { on[type] = f; },
    };
    vm.runInNewContext(SOURCE.replace('__VERSION__', build).replace('__FILES__', JSON.stringify([...FILES, '/new.png'])), { self, caches, fetch, URL, Response, Promise, Date, Set, Error, decodeURIComponent, console: { log() {} } });
    const send = async (type, event) => { let p; on[type]({ ...event, waitUntil: (x) => { p = x; }, respondWith: (x) => { p = x; } }); return p; };
    return {
      self,
      activate: () => send('activate', {}),
      loaded: (files = FILES) => send('message', { data: { type: 'loaded', urls: files.map((f) => SITE + f) } }),
      get: async (p) => (await send('fetch', { request: { method: 'GET', url: SITE + p, mode: p === '/' ? 'navigate' : 'cors' } })).text(),
    };
  };
  return { net, stores, worker };
}

/** Build A is installed, and works offline. */
async function withBuildA() {
  const s = setUp();
  s.net.deploy('A');
  const a = s.worker('A');
  await a.activate();
  await a.loaded();
  return { ...s, a };
}

const offline = async (net, w) => {
  net.down = true;
  const got = [await w.get('/'), await w.get('/main.dart.wasm')];
  net.down = false;
  return got;
};
const A = ['A/index.html', 'A/main.dart.wasm'], B = ['B/index.html', 'B/main.dart.wasm'];

test('after a visit the game works offline', async () => {
  const { net, a } = await withBuildA();
  assert.deepEqual(await offline(net, a), A);
});

// Cloudflare Pages redirects /index.html to /, and a browser refuses a redirected answer for a page.
test('a page the host redirects is saved without the redirect', async () => {
  const { net, stores, worker } = setUp();
  net.deploy('A');
  net.redirects = ['/index.html'];
  const a = worker('A');
  await a.loaded();
  assert.equal(stores.get('warmer-app-A').get('/index.html').redirected, false);
  assert.deepEqual(await offline(net, a), A);
});

test('an update takes over once it has every file, and then removes the old one', async () => {
  const { net, stores, worker } = await withBuildA();
  net.deploy('B');
  const b = worker('B');
  await b.loaded([...FILES, '/only-in-build-A.png']);
  assert.equal(b.self.skipped, true);
  await b.activate();
  assert.deepEqual([...stores.keys()].filter((n) => n.startsWith('warmer-app-')), ['warmer-app-B']);
  assert.deepEqual(await offline(net, b), B);
});

for (const [name, fault] of [['a server error', 500], ['a cut download', 'CUT'], ['a missing file', 404]]) {
  test(`${name} during an update keeps the old offline copy`, async () => {
    const { net, worker } = await withBuildA();
    net.deploy('B');
    net.files['/main.dart.wasm'] = fault;
    const b = worker('B');
    await b.loaded();
    assert.equal(b.self.skipped, false);
    // The browser starts the new worker by itself once every tab is closed.
    await b.activate();
    assert.deepEqual(await offline(net, b), A);
    // Online it must not mix in the old files.
    net.deploy('B');
    assert.equal(await b.get('/main.dart.wasm'), 'B/main.dart.wasm');
    await b.loaded();
    assert.deepEqual(await offline(net, b), B);
  });
}

test('a half-written cache is not used, and is replaced', async () => {
  const { net, stores, worker } = setUp();
  net.deploy('A');
  stores.set('warmer-app-A', new Map([['/main.dart.wasm', new Response('half')]]));
  const a = worker('A');
  assert.equal(await a.get('/main.dart.wasm'), 'A/main.dart.wasm');
  await a.loaded();
  assert.deepEqual(await offline(net, a), A);
});

test('an old worker never saves files of a newer build, nor touches its cache', async () => {
  const { net, stores, worker, a } = await withBuildA();
  net.deploy('B');
  net.files['/new.png'] = 'B/new.png';
  stores.set('warmer-app-B', new Map([['/index.html', new Response('B/index.html')]])); // being filled
  await a.loaded([...FILES, '/new.png']);
  assert.equal(stores.get('warmer-app-A').has('/new.png'), false);
  assert.equal(stores.get('warmer-app-B').size, 1);
  assert.ok(worker);
});

test('two tabs saving at once give one complete copy', async () => {
  const { net, worker } = setUp();
  net.deploy('A');
  const a = worker('A');
  await Promise.all([a.loaded(), a.loaded()]);
  assert.deepEqual(await offline(net, a), A);
});
