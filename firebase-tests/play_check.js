/**
 * Plays one guess on the live site, like a first-time visitor. Run daily by
 * .github/workflows/daily-play-check.yml.
 *
 * smoke_check.js proves the engine started, and scripts/check_uptime.py proves the files are
 * served. Neither notices a page that opens but cannot be played; this does.
 *
 *   node firebase-tests/play_check.js [URL]     CHROME_PATH overrides the browser.
 *
 * Exit 0 = today's puzzle loaded and a guess got a rank. Exit 1 = it did not, twice in a row.
 */
const puppeteer = require('puppeteer-core');

const TARGET = process.argv[2] || 'https://playwarmer.vercel.app/';
const CHROME = process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const WORD = 'doorbell'; // in the word list, and not an answer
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

async function playOnce() {
  const browser = await puppeteer.launch({ executablePath: CHROME, headless: 'new', args: ['--no-sandbox'] });
  try {
    const page = await browser.newPage();
    await page.setViewport({ width: 390, height: 844 });
    const errors = [];
    let puzzleDay = null;
    page.on('pageerror', (e) => errors.push(String(e.message).slice(0, 200)));
    page.on('response', (r) => {
      const m = r.url().match(/\/en\/(\d{4}-\d{2}-\d{2})\.json\.gz/);
      if (m && r.ok()) puzzleDay = m[1];
    });

    const response = await page.goto(TARGET, { waitUntil: 'domcontentloaded', timeout: 60000 });
    if (!response || !response.ok()) throw new Error(`The page answered HTTP ${response && response.status()}`);
    await page.waitForSelector('flt-semantics-placeholder', { timeout: 60000 })
      .catch(() => { throw new Error('The game did not start within 60 s'); });
    await sleep(1500);
    await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());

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
    if (puzzleDay !== today) throw new Error(`Expected the puzzle of ${today}, but the game loaded ${puzzleDay || 'none'}`);
    if (errors.length) throw new Error(`Page errors: ${errors.join(' | ')}`);
    return `puzzle ${puzzleDay}, guess: ${row.label.replace(/\s+/g, ' ')}`;
  } finally {
    await browser.close();
  }
}

(async () => {
  console.log(`URL: ${TARGET}`);
  for (let attempt = 1; attempt <= 2; attempt++) {
    try {
      console.log(`PASS (attempt ${attempt}): ${await playOnce()}`);
      return;
    } catch (e) {
      console.log(`FAIL (attempt ${attempt}): ${e.message}`);
    }
  }
  process.exitCode = 1;
})();
