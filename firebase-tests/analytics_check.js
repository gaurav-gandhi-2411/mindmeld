/**
 * Plays a scripted session on a local web build and checks what reaches a stand-in for GoatCounter
 * (docs/analytics.md). Nothing is sent to GoatCounter or Firebase. Not run by CI.
 *
 * A build with analytics pointed at the stand-in, then this script against it:
 *   (cd app && flutter build web --release --no-web-resources-cdn --wasm \
 *        --dart-define=GOATCOUNTER_CODE=http://127.0.0.1:8765/count)
 *   uv run --no-project python scripts/make_web_sw.py --build-dir app/build/web
 *   node firebase-tests/analytics_check.js app/build/web
 *
 * A build with analytics off, which must send nothing:
 *   (cd app && flutter build web --release --no-web-resources-cdn --wasm \
 *        --dart-define=GOATCOUNTER_CODE=)
 *   uv run --no-project python scripts/make_web_sw.py --build-dir app/build/web
 *   node firebase-tests/analytics_check.js app/build/web --off
 *
 * Exit 0 = every check passed.
 */
const assert = require('node:assert');
const { spawn } = require('node:child_process');
const crypto = require('node:crypto');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const zlib = require('node:zlib');
const puppeteer = require('puppeteer-core');

const CHROME_PATH =
  process.env.CHROME_PATH || 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe';
const BUILD = process.argv[2];
const OFF = process.argv.includes('--off');
const STAND_IN_PORT = 8765;
const SITE_PORT = 8766;
const SITE = `http://127.0.0.1:${SITE_PORT}/`;
const BLOCKED = ['*.googleapis.com', 'www.gstatic.com', '*.firebaseio.com', '*.firebaseapp.com',
  'goatcounter.com', '*.goatcounter.com', 'gc.zgo.at'];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// --- puzzles ----------------------------------------------------------------

const sha1 = (s) => crypto.createHash('sha1').update(s).digest();
const xor = (bytes, salt) => {
  const key = sha1(`${salt}mindmeld-secret-v1`);
  return Buffer.from(bytes.map((b, i) => b ^ key[i % key.length]));
};

/** Today in local time, as the app computes it. */
const today = () => new Date().toLocaleDateString('en-CA');

/** A small stand-in for today's puzzle: [answer] wins, [other] has rank 2, [english] is nudged. */
function puzzle(lang, answer, other, english) {
  const salt = '7ca5996a071e2723';
  const hash = (w) => sha1(w + salt).toString('hex').slice(0, 12);
  return zlib.gzipSync(JSON.stringify({
    v: 3, lang, date: today(), model: 'test', n: 5000, salt, maxGuesses: 15, hints: [],
    words: { [hash(answer)]: [1, 65535], [hash(other)]: [2, 60000] },
    s: xor(Buffer.from(answer), salt).toString('base64'),
    ...(english && { near: [hash(english)] }),
  }));
}

/** The tutorial's answer, read from the puzzle the app ships with. */
function tutorialAnswer() {
  const file = path.join(BUILD, 'assets', 'assets', 'payloads', 'onboarding', 'en.json.gz');
  const p = JSON.parse(zlib.gunzipSync(fs.readFileSync(file)));
  return xor(Buffer.from(p.s, 'base64'), p.salt).toString();
}

// --- driving the app through its semantics tree -----------------------------

const nodes = (page) => page.evaluate(() => [...document.querySelectorAll('flt-semantics')].map((e) => {
  const r = e.getBoundingClientRect();
  const own = [...e.childNodes].filter((n) => n.nodeType === 3 || n.tagName === 'SPAN')
    .map((n) => n.textContent).join('');
  const label = (e.getAttribute('aria-label') || own || '').trim();
  return { label, x: r.x + r.width / 2, y: r.y + r.height / 2, area: r.width * r.height };
}).filter((n) => n.label && n.area > 0));

async function find(page, re, ms = 20000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(250)) {
    const hits = (await nodes(page)).filter((n) => re.test(n.label));
    if (hits.length) return hits.sort((a, b) => a.area - b.area)[0];
  }
  throw new Error(`not on screen: ${re}\n${(await nodes(page)).map((n) => n.label).join('\n')}`);
}

async function tap(page, re) {
  const n = await find(page, re);
  await page.mouse.click(n.x, n.y);
  await sleep(900);
}

async function guess(page, word) {
  const field = await page.waitForSelector('flt-semantics input, flt-semantics textarea', { timeout: 20000 });
  await field.click();
  await sleep(200);
  await page.keyboard.down('Control');
  await page.keyboard.press('KeyA');
  await page.keyboard.up('Control');
  await page.keyboard.type(word, { delay: 15 });
  await page.keyboard.press('Enter');
  await sleep(1500);
}

/** Wait for the app, and switch on its semantics tree. */
async function ready(page) {
  await page.waitForSelector('flt-semantics-placeholder, flt-semantics', { timeout: 60000 });
  await sleep(1500);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForSelector('flt-semantics', { timeout: 20000 });
  await sleep(1000);
}

async function session(page) {
  await page.goto(SITE, { waitUntil: 'domcontentloaded' });
  await ready(page);
  // Tutorial, won with the first guess.
  await guess(page, tutorialAnswer());
  await tap(page, /^Play today's puzzle/);
  // Today's English puzzle, won in two.
  await guess(page, 'qqzzy'); // not in the word list
  await guess(page, 'cat');
  await guess(page, 'kitten');
  await tap(page, /Copy & Share/);
  await tap(page, /^Close/);
  await tap(page, /^Image/);
  // Today's Hinglish puzzle: the nudge, then given up.
  await tap(page, /^Settings/);
  await tap(page, /^Hinglish/);
  await tap(page, /^Puzzle\s*(Tab|$)/);
  await guess(page, 'book'); // the English name of the answer
  await guess(page, 'paani');
  await tap(page, /^Give up/);
  await tap(page, /^Give up$/); // the confirmation
  await tap(page, /Copy & Share/);
  await tap(page, /^Close/);
  await tap(page, /^Image/);
  // A reload is a new visit; nothing finished is reported again.
  await page.reload({ waitUntil: 'domcontentloaded' });
  await ready(page);
  await find(page, /Copy & Share/);
  await sleep(2000);
}

const EXPECTED = [
  'visit/en', 'first-guess/en', 'tutorial-finished/en', 'not-in-list/en', 'daily-started/en',
  'daily-finished/en/win/2', 'share/en', 'share/en', 'nudge/hi-en', 'daily-started/hi-en',
  'daily-finished/hi-en/loss/1', 'share/hi-en', 'share/hi-en', 'visit/hi-en',
];

// --- run --------------------------------------------------------------------

async function main() {
  assert.ok(BUILD, 'usage: node analytics_check.js <web build dir> [--off]');
  const hits = [];
  const standIn = http.createServer((req, res) => {
    hits.push({ method: req.method, url: req.url, headers: req.headers });
    // A cookie the browser must not keep.
    res.writeHead(200, { 'Set-Cookie': 'standin=1; Path=/' }).end();
  });
  await new Promise((r) => standIn.listen(STAND_IN_PORT, '127.0.0.1', r));
  const server = spawn(process.execPath,
    [path.join(__dirname, 'perf', 'static_server.js'), BUILD, String(SITE_PORT)]);
  let browser;
  try {
    await new Promise((resolve, reject) => {
      server.stdout.once('data', resolve);
      server.once('exit', () => reject(new Error('the static server did not start')));
    });
    browser = await puppeteer.launch({
      executablePath: CHROME_PATH,
      headless: 'new',
      args: ['--no-sandbox', `--host-resolver-rules=${BLOCKED.map((h) => `MAP ${h} ~NOTFOUND`).join(', ')}`],
    });
    const page = await browser.newPage();
    await page.setViewport({ width: 500, height: 1000 });
    const counted = []; // every request the page makes towards GoatCounter or the stand-in
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    const puzzles = {
      en: puzzle('en', 'kitten', 'cat'),
      'hi-en': puzzle('hi-en', 'kitaab', 'paani', 'book'),
    };
    await page.setBypassServiceWorker(true); // so that the puzzles below are the ones loaded
    await page.setRequestInterception(true);
    const onRequest = (r) => {
      const url = r.url();
      if (/goatcounter|gc\.zgo\.at/.test(new URL(url).host) || url.includes(`:${STAND_IN_PORT}/`)) {
        counted.push(url);
      }
      if (!url.includes('/mindmeld-payloads/')) return r.continue();
      const lang = Object.keys(puzzles).find((l) => url.endsWith(`/${l}/${today()}.json.gz`));
      r.respond({
        status: lang ? 200 : 404,
        contentType: 'application/gzip',
        headers: { 'access-control-allow-origin': '*' },
        body: lang ? puzzles[lang] : '',
      });
    };
    page.on('request', onRequest);

    await session(page);

    if (OFF) {
      assert.deepEqual([hits.length, counted], [0, []], 'analytics off, yet something was requested');
    } else {
      // With the service worker in charge, a reload is still counted once and nothing is kept.
      page.off('request', onRequest);
      await page.setRequestInterception(false);
      await page.setBypassServiceWorker(false);
      await page.evaluate(() => navigator.serviceWorker.ready.then(() => true));
      await page.reload({ waitUntil: 'domcontentloaded' }); // now under the worker
      await page.waitForFunction(() => navigator.serviceWorker.controller, { timeout: 30000 });
      await ready(page);
      await sleep(2000);
      const before = hits.length - 1; // less the visit just counted
      const soFar = hits.length;
      await page.reload({ waitUntil: 'domcontentloaded' });
      await ready(page);
      await sleep(7000); // the worker is sent the loaded files 5 s after the first frame
      assert.equal(hits.length, soFar + 1, 'one visit per load under the service worker');
      const cached = await page.evaluate(async () => {
        const urls = [];
        for (const name of await caches.keys()) {
          for (const r of await (await caches.open(name)).keys()) urls.push(r.url);
        }
        return urls;
      });
      assert.ok(cached.length > 0, 'the service worker saved nothing');
      assert.deepEqual(cached.filter((u) => u.includes(`:${STAND_IN_PORT}/`)), []);

      for (const h of hits) console.log(`${h.method} ${h.url}`);
      const got = hits.slice(0, before).map((h) => new URL(h.url, SITE).searchParams.get('p'));
      assert.deepEqual([...got].sort(), [...EXPECTED].sort());
      for (const { method, url, headers } of hits) {
        const q = new URL(url, SITE).searchParams;
        const visit = q.get('p').startsWith('visit/');
        assert.equal(method, 'GET');
        assert.equal(headers.cookie, undefined, 'a cookie was sent');
        assert.equal(headers.referer, undefined, 'a referrer was sent');
        assert.deepEqual([...q.keys()].sort(), visit ? ['p', 'rnd', 't']
          : q.get('t') === 'first-guess' ? ['e', 'p', 'rnd', 't'] : ['e', 'ns', 'p', 'rnd', 't']);
      }
      console.log(`request headers: ${Object.keys(hits[0].headers).sort().join(', ')}`);
    }
    const cookies = await browser.cookies();
    assert.deepEqual(cookies, [], 'a cookie was stored');
    assert.deepEqual(errors, [], 'page errors');
    console.log(OFF
      ? `PASS: analytics off, 0 requests (${hits.length} at the stand-in)`
      : `PASS: ${hits.length} requests, no cookies, no referrer`);
  } finally {
    await browser?.close();
    server.kill();
    standIn.close();
    standIn.closeAllConnections();
  }
}

main().catch((e) => {
  console.error(`FAIL: ${e.message}`);
  process.exitCode = 1;
});
