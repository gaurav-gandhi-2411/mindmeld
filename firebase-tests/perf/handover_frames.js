// Temporary (branch investigate/playable only): every frame the browser shows around the moment the
// loading screen goes, so that a blank or half-drawn frame would be seen.
// node handover_frames.js URL OUT_DIR reduce|no-preference
const fs = require('fs');
const puppeteer = require('puppeteer-core');
const [, , URL_, OUT, MOTION] = process.argv;
(async () => {
  const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH, headless: 'new', args: ['--no-sandbox'] });
  const page = await browser.newPage();
  await page.setViewport({ width: 390, height: 844, deviceScaleFactor: 1, isMobile: true, hasTouch: true });
  await page.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: MOTION }]);
  await page.evaluateOnNewDocument(() => {
    new MutationObserver(() => {
      if (document.getElementById('warmer-loading')) window.__seen = true;
      else if (window.__seen) window.__gone ??= Date.now();
    }).observe(document, { subtree: true, childList: true });
  });
  const cdp = await page.createCDPSession();
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: 4 });
  const frames = [];
  cdp.on('Page.screencastFrame', ({ data, sessionId, metadata }) => {
    frames.push({ data, at: Math.round(metadata.timestamp * 1000) });
    cdp.send('Page.screencastFrameAck', { sessionId }).catch(() => {});
  });
  await cdp.send('Page.startScreencast', { format: 'png', everyNthFrame: 1 });
  await page.goto(URL_);
  await page.waitForFunction(() => window.__gone, { timeout: 60000 });
  await new Promise((r) => setTimeout(r, 1500));
  const gone = await page.evaluate(() => window.__gone);
  fs.mkdirSync(OUT, { recursive: true });
  // The last three frames before the removal and every one after it.
  const first = Math.max(0, frames.findIndex((f) => f.at >= gone) - 3);
  frames.slice(first).forEach((f, i) => fs.writeFileSync(`${OUT}/${String(i).padStart(2, '0')}_${f.at - gone}ms.png`, Buffer.from(f.data, 'base64')));
  await page.screenshot({ path: `${OUT}/settled.png` });
  console.log(`${OUT}: ${frames.length} frames, removed at ${gone}`);
  await browser.close();
})();
