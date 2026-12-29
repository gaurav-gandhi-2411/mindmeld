// A forward proxy that puts all of a browser's traffic on one shared 1.6 Mbps / 150 ms link.
const net = require('net'), http = require('http');
const BPS = 1.6e6, RTT = 150;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const state = { free: 0, bytes: 0, byHost: {} };
// Copy with rationing, in order; close `to` only after the last byte.
function down(from, to, host) {
  (async () => {
    try {
      for await (const buf of from) {
        state.bytes += buf.length; state.byHost[host] = (state.byHost[host] || 0) + buf.length;
        for (let i = 0; i < buf.length; i += 2048) {
          const part = buf.subarray(i, i + 2048), now = Date.now();
          state.free = Math.max(state.free, now) + (part.length * 8000) / BPS;
          if (state.free - now > 1) await sleep(state.free - now);
          if (!to.destroyed) to.write(part);
        }
      }
      to.end();
    } catch (e) { to.destroy(); }
  })();
}
const proxy = http.createServer((req, res) => { // plain http (localhost)
  const u = new URL(req.url);
  setTimeout(() => {
    const r = http.request({ host: u.hostname, port: u.port, path: u.pathname + u.search, method: req.method, headers: req.headers }, (ans) => { res.writeHead(ans.statusCode, ans.headers); down(ans, res, u.host); });
    r.on('error', () => res.destroy());
    req.pipe(r);
  }, RTT);
});
proxy.on('connect', (req, client, head) => { // https
  const [h, p] = req.url.split(':');
  const s = net.connect(Number(p), h, () => {
    setTimeout(() => client.write('HTTP/1.1 200 OK\r\n\r\n'), RTT);
    if (head.length) s.write(head);
    client.on('data', (b) => setTimeout(() => !s.destroyed && s.write(b), RTT));
    down(s, client, h);
  });
  s.on('error', () => client.destroy());
  client.on('error', () => s.destroy());
  client.on('close', () => s.destroy());
});
module.exports = { proxy, state };
