// A forward proxy that puts all of a browser's traffic on one shared, slowed-down link.
// `mbps: 0` means no limit (bytes are still counted). Run this file directly to check that it
// delivers the speed it claims: node link_proxy.js
const net = require('net'), http = require('http');
const link = { mbps: 1.6, rtt: 150 };
const state = { free: 0, bytes: 0, byHost: {} };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Timers fire late (up to 16 ms on Windows). Without this allowance every late wake-up is lost
// time, and a single download ran at 1.31 Mbps instead of 1.6.
const CATCH_UP_MS = 40;
function reset() { Object.assign(state, { free: 0, bytes: 0, byHost: {} }); }
// Copy in order at the link's speed; close `to` only after the last byte.
async function down(from, to, host) {
  try {
    for await (const buf of from) {
      state.bytes += buf.length; state.byHost[host] = (state.byHost[host] || 0) + buf.length;
      if (!link.mbps) { to.write(buf); continue; }
      for (let i = 0; i < buf.length; i += 2048) {
        const part = buf.subarray(i, i + 2048);
        state.free = Math.max(state.free, Date.now() - CATCH_UP_MS) + (part.length * 8) / (link.mbps * 1000);
        const wait = state.free - Date.now();
        if (wait > 1) await sleep(wait);
        if (!to.destroyed) to.write(part);
      }
    }
    to.end();
  } catch { to.destroy(); }
}
const proxy = http.createServer((req, res) => { // plain http (localhost)
  const u = new URL(req.url);
  setTimeout(() => {
    const r = http.request({ host: u.hostname, port: u.port, path: u.pathname + u.search, method: req.method, headers: req.headers }, (ans) => { res.writeHead(ans.statusCode, ans.headers); down(ans, res, u.host); });
    r.on('error', () => res.destroy());
    req.pipe(r);
  }, link.rtt);
});
proxy.on('connect', (req, client, head) => { // https
  const [h, p] = req.url.split(':');
  const s = net.connect(Number(p), h, () => {
    setTimeout(() => client.write('HTTP/1.1 200 OK\r\n\r\n'), link.rtt);
    if (head.length) s.write(head);
    client.on('data', (b) => setTimeout(() => !s.destroyed && s.write(b), link.rtt));
    down(s, client, h);
  });
  s.on('error', () => client.destroy());
  client.on('error', () => s.destroy());
  client.on('close', () => s.destroy());
});
module.exports = { proxy, state, link, reset };

if (require.main === module) {
  const listen = (s) => new Promise((r) => s.listen(0, '127.0.0.1', () => r(s.address().port)));
  (async () => {
    const files = http.createServer((q, r) => r.end(Buffer.alloc(Number(q.url.slice(1)), 97)));
    const from = await listen(files), via = await listen(proxy);
    const get = (n) => new Promise((ok) => http.get({ host: '127.0.0.1', port: via, path: `http://127.0.0.1:${from}/${n}` }, (r) => { const t = Date.now(); r.resume(); r.on('end', () => ok(Date.now() - t)); }));
    let bad = 0;
    for (const mbps of [1.6, 9]) {
      for (const streams of [1, 4]) {
        link.mbps = mbps; link.rtt = 20; reset();
        const each = Math.round((mbps * 1e6 * 5) / 8 / streams); // about 5 s
        const ms = Math.max(...(await Promise.all(Array.from({ length: streams }, () => get(each)))));
        const got = (each * streams * 8) / ms / 1000, ok = Math.abs(got / mbps - 1) < 0.05;
        if (!ok) bad++;
        console.log(ok ? 'ok  ' : 'FAIL', `${mbps} Mbps, ${streams} download(s): delivered ${got.toFixed(2)}`);
      }
    }
    process.exit(bad ? 1 : 0);
  })();
}
