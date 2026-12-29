// node firebase-tests/perf/link_perf.js URL [runs] : first visit over ONE shared 1.6 Mbps / 150 ms link, 4x CPU.
// "Playable" = the guess field exists, as in the audit. Unlike page throttling, this also slows the
// offline-cache worker, so background downloads compete with the page as they do on a phone.
const puppeteer = require('puppeteer-core');
const { proxy, state } = require('./link_proxy.js');
const [, , URL_, RUNS = '3'] = process.argv;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
(async () => {
  await new Promise((r) => proxy.listen(0, '127.0.0.1', r));
  for (let i = 0; i < Number(RUNS); i++) {
    Object.assign(state, { free: 0, bytes: 0, byHost: {} });
    const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: 'new',
      args: ['--no-sandbox', `--proxy-server=http://127.0.0.1:${proxy.address().port}`, '--proxy-bypass-list=<-loopback>', '--disable-background-networking', '--disable-component-update', '--disable-quic'] });
    const page = await browser.newPage();
    await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true });
    const c = await page.createCDPSession();
    await c.send('Emulation.setCPUThrottlingRate', { rate: 4 });
    const t0 = Date.now(); let fcp = null, input = null;
    page.goto(URL_, { waitUntil: 'domcontentloaded', timeout: 90000 }).catch((e) => console.log('goto', e.message));
    while (Date.now() - t0 < 90000 && !input) {
      const s = await page.evaluate(() => {
        const p = document.querySelector('flt-semantics-placeholder'); if (p) p.click();
        const f = performance.getEntriesByName('first-contentful-paint')[0];
        return { f: f && Math.round(f.startTime), i: !!document.querySelector('flt-semantics input, flt-semantics-host input, input[aria-label]') };
      }).catch(() => ({}));
      if (s.f && !fcp) fcp = s.f;
      if (s.i) input = Date.now() - t0;
      await sleep(100);
    }
    console.log(JSON.stringify({ first_paint_s: fcp && +(fcp / 1000).toFixed(1), playable_s: input && +(input / 1000).toFixed(1), kb_by_then: Math.round(state.bytes / 1024), kb_by_host: Object.fromEntries(Object.entries(state.byHost).map(([k, v]) => [k, Math.round(v / 1024)])) }));
    await browser.close();
  }
  process.exit(0);
})();
