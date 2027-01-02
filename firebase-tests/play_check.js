/**
 * Plays one guess on the live site, like a first-time visitor. Run daily by
 * .github/workflows/daily-play-check.yml.
 *
 * smoke_check.js proves the engine started, and the Payload monitor in mindmeld-payloads checks
 * that the files are served. Neither notices a page that opens but cannot be played; this does.
 *
 *   node firebase-tests/play_check.js [URL] [en|hi-en]     CHROME_PATH overrides the browser.
 *
 * Exit 0 = today's puzzle loaded and a guess got a rank. Exit 1 = it did not, twice in a row.
 */
const zlib = require('zlib');
const puppeteer = require('puppeteer-core');

const TARGET = process.argv[2] || 'https://playwarmer.vercel.app/';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const LANG = process.argv[3] || 'en';
const WORD = { en: 'doorbell', 'hi-en': 'chashma' }[LANG]; // in the word list, and not an answer
const ATTEMPT_MS = Number(process.env.ATTEMPT_MS || 120000); // a frozen page never answers
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Flutter draws on a canvas; its accessibility tree is the only readable text on the page.
const readNodes = (page) =>
  page.evaluate(() =>
    [...document.querySelectorAll('flt-semantics')]
      .map((e) => {
        const own = [...e.childNodes].filter((n) => n.nodeType === 3 || n.tagName === 'SPAN');
        const r = e.getBoundingClientRect();
        return {
          label: (e.getAttribute('aria-label') || own.map((n) => n.textContent).join('')).trim(),
          x: r.x + r.width / 2, y: r.y + r.height / 2, area: r.width * r.height,
        };
      })
      .filter((n) => n.label && n.area > 0));

async function waitForLabel(page, re, what, ms = 30000) {
  const end = Date.now() + ms;
  for (;;) {
    const nodes = await readNodes(page);
    const hit = nodes.filter((n) => re.test(n.label)).sort((a, b) => a.area - b.area)[0];
    if (hit) return hit;
    if (Date.now() > end) {
      throw new Error(`${what}. On screen: ${nodes.map((n) => n.label.replace(/\s+/g, ' ')).join(' | ').slice(0, 600) || '(nothing)'}`);
    }
    await sleep(250);
  }
}

// The date inside the file, not the one in its name: a stale copy under today's name must fail.
const dateInside = (raw) => JSON.parse(raw[0] === 0x1f ? zlib.gunzipSync(raw) : raw).date;

async function playOnce() {
  const browser = await puppeteer.launch({ executablePath: CHROME, headless: 'new', args: ['--no-sandbox'] });
  let timer;
  const tooLong = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`The page stopped responding (no result in ${ATTEMPT_MS / 1000} s)`)), ATTEMPT_MS);
  });
  try {
    return await Promise.race([play(browser), tooLong]);
  } finally {
    clearTimeout(timer);
    // A frozen page ignores a polite close.
    await Promise.race([browser.close().catch(() => {}), sleep(5000)]);
    browser.process()?.kill('SIGKILL');
  }
}

async function play(browser) {
  const page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844 });
  const errors = [];
  let puzzleDay = null; // resolves to the date in the last puzzle loaded in this language
  const puzzleUrl = new RegExp(`/${LANG}/\\d{4}-\\d{2}-\\d{2}\\.json\\.gz`);
  page.on('pageerror', (e) => errors.push(String(e.message).slice(0, 200)));
  page.on('response', (r) => {
    if (puzzleUrl.test(r.url()) && r.ok()) {
      puzzleDay = r.buffer().then(dateInside).catch((e) => `unreadable (${e.message})`);
    }
  });

  const response = await page.goto(TARGET, { waitUntil: 'domcontentloaded', timeout: 60000 });
  if (!response || !response.ok()) throw new Error(`The page answered HTTP ${response && response.status()}`);
  await page.waitForSelector('flt-semantics-placeholder', { timeout: 60000 })
    .catch(() => { throw new Error('The game did not start within 60 s'); });
  await sleep(1500);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());

  if (LANG === 'hi-en') {
    const hinglish = await waitForLabel(page, /^Hinglish$/, 'The first-visit screen has no Hinglish button');
    await page.mouse.click(hinglish.x, hinglish.y);
    await sleep(1500);
  }
  const skip = await waitForLabel(page, /^Skip to today/, 'The first-visit screen did not appear');
  await page.mouse.click(skip.x, skip.y);
  await waitForLabel(page, /^TODAY'S CLUE/, "Today's puzzle did not appear");
  await sleep(1500);

  const input = await page.waitForSelector('flt-semantics input, flt-semantics textarea', { timeout: 15000 });
  await input.click();
  await sleep(300);
  await page.keyboard.type(WORD, { delay: 20 });
  await page.keyboard.press('Enter');
  const row = await waitForLabel(page, new RegExp(`^${WORD}\\s+#\\d+`), 'The guess got no rank', 15000);

  // The game goes by the player's own calendar day.
  const today = await page.evaluate(() => {
    const d = new Date();
    return [d.getFullYear(), d.getMonth() + 1, d.getDate()].map((n) => String(n).padStart(2, '0')).join('-');
  });
  const loaded = await puzzleDay;
  if (loaded !== today) throw new Error(`Expected the puzzle of ${today}, but the game loaded ${loaded || 'none'}`);
  if (errors.length) throw new Error(`Page errors: ${errors.join(' | ')}`);
  return `puzzle ${loaded}, guess: ${row.label.replace(/\s+/g, ' ')}`;
}

(async () => {
  console.log(`URL: ${TARGET} (${LANG})`);
  for (let attempt = 1; attempt <= 2; attempt++) {
    try {
      console.log(`PASS (attempt ${attempt}): ${await playOnce()}`);
      process.exit(0);
    } catch (e) {
      console.log(`FAIL (attempt ${attempt}): ${e.message}`);
    }
  }
  process.exit(1); // not exitCode: a browser that will not die must not keep this alive
})();
