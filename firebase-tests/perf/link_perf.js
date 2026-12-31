// First visit with an empty browser, everything (page, offline cache, all hosts) on one shared link.
// node firebase-tests/perf/link_perf.js URL [RUNS] [NAME:MBPS:DELAY_MS:CPU_SLOWDOWN:mobile|desktop]
// MBPS 0 means no limit. The settings used for published numbers are in web-speed.yml.
// "Playable" = the guess box exists and the loading screen no longer covers it. "Total" = everything downloaded until 8 quiet seconds.
const puppeteer = require('puppeteer-core');
const { proxy, state, link, reset } = require('./link_proxy.js');
const [, , URL_, RUNS = '3', SETTINGS = 'slow:1.6:150:4:mobile'] = process.argv;
const [NAME, mbps, rtt, cpu, view] = SETTINGS.split(':');
const P = { mbps: Number(mbps), rtt: Number(rtt), cpu: Number(cpu), mobile: view === 'mobile' };
if (!URL_ || !(P.mbps >= 0 && P.rtt >= 0 && P.cpu >= 1) || !['mobile', 'desktop'].includes(view)) {
  console.error('Bad arguments. Usage: link_perf.js URL [RUNS] [NAME:MBPS:DELAY_MS:CPU_SLOWDOWN:mobile|desktop]');
  process.exit(2);
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Two decimals: with one, a first paint under 50 ms read as 0, which the report counts as missing.
const secs = (ms) => ms && +(ms / 1000).toFixed(2);
const INPUT = 'flt-semantics input, flt-semantics-host input, input[aria-label]';

// Runs in the page before its own scripts. Each time is in ms since navigation and is taken as the
// change happens, so it does not wait for the next look from here.
//   box: the guess box exists. done: the loading screen starts to go (class wl-done). gone: it is
//   removed. usable: the box exists and nothing covers it (no screen, or one that is going).
function watch(input) {
  const times = (window.__times = {});
  const mark = (key) => { times[key] ??= Math.round(performance.now()); };
  addEventListener('flutter-first-frame', () => mark('first_frame_ms'), { once: true });
  addEventListener('warmer-ready', () => mark('ready_ms'), { once: true });
  let covered = false;
  new MutationObserver(() => {
    const screen = document.getElementById('warmer-loading');
    const going = screen?.classList.contains('wl-done');
    covered ||= !!screen;
    if (covered && (!screen || going)) mark('done_ms');
    if (covered && !screen) mark('gone_ms');
    if (!document.querySelector(input)) return;
    mark('box_ms');
    if (!screen || going) mark('usable_ms');
  }).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['class'] });
}
(async () => {
  await new Promise((r) => proxy.listen(0, '127.0.0.1', r));
  for (let i = 0; i < Number(RUNS); i++) {
    Object.assign(link, { mbps: P.mbps, rtt: P.rtt }); reset();
    const browser = await puppeteer.launch({
      executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new',
      args: ['--no-sandbox', `--proxy-server=http://127.0.0.1:${proxy.address().port}`, '--proxy-bypass-list=<-loopback>', '--disable-background-networking', '--disable-component-update', '--disable-quic'],
    });
    try {
      const page = await browser.newPage();
      await page.setViewport(P.mobile ? { width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true } : { width: 1366, height: 768 });
      const c = await page.createCDPSession();
      await c.send('Emulation.setCPUThrottlingRate', { rate: P.cpu });
      await page.evaluateOnNewDocument(watch, INPUT);
      const t0 = Date.now(); let fcp = null, input = null;
      page.goto(URL_, { waitUntil: 'domcontentloaded', timeout: 120000 }).catch((e) => console.log('goto', e.message));
      while (Date.now() - t0 < 120000 && !input) {
        const s = await page.evaluate((input) => {
          const p = document.querySelector('flt-semantics-placeholder'); if (p) p.click();
          const f = performance.getEntriesByName('first-contentful-paint')[0];
          return { f: f && Math.round(f.startTime), i: !document.getElementById('warmer-loading') && !!document.querySelector(input) };
        }, INPUT).catch(() => ({}));
        if (s.f && !fcp) fcp = s.f;
        if (s.i) input = Date.now() - t0;
        await sleep(50);
      }
      const then = state.bytes;
      const times = await page.evaluate(() => window.__times);
      for (let last = -1, quiet = Date.now(); Date.now() - quiet < 8000 && Date.now() - t0 < 300000; await sleep(250)) {
        if (state.bytes !== last) { last = state.bytes; quiet = Date.now(); }
      }
      const own = Object.entries(state.byHost).filter(([h]) => !/google\.com$/.test(h)); // drop Chrome's own calls
      console.log(JSON.stringify({ profile: NAME, first_paint_s: secs(fcp), playable_s: secs(input), ...times, kb_when_playable: Math.round(then / 1024), kb_total: Math.round(own.reduce((a, [, b]) => a + b, 0) / 1024), kb_by_host: Object.fromEntries(own.map(([h, b]) => [h, Math.round(b / 1024)])) }));
    } finally { await browser.close(); }
  }
  process.exit(0);
})();
