// node static_server.js DIR PORT : serves a finished web build roughly the way Vercel does.
// Brotli, ETag with 304, the Cache-Control from DIR/vercel.json, and /join/* -> index.html.
// Brotli quality 5 is a little stronger than what Vercel sends, so sizes here are slightly lower
// than on the live site. Both sides of a comparison are served the same way.
const http = require('http'), fs = require('fs'), path = require('path'), zlib = require('zlib'), crypto = require('crypto');
const DIR = path.resolve(process.argv[2]), PORT = Number(process.argv[3]);
const config = JSON.parse(fs.readFileSync(path.join(DIR, 'vercel.json'), 'utf8'));
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png', '.otf': 'font/otf', '.ttf': 'font/ttf', '.woff2': 'font/woff2' };
const COMPRESSED = ['.png', '.gz', '.woff2'];
const files = new Map();

function load(name) {
  if (files.has(name)) return files.get(name);
  const file = path.join(DIR, name);
  if (!file.startsWith(DIR + path.sep) || !fs.existsSync(file) || !fs.statSync(file).isFile()) return null;
  const raw = fs.readFileSync(file), ext = path.extname(name), zip = !COMPRESSED.includes(ext);
  const entry = {
    body: zip ? zlib.brotliCompressSync(raw, { params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 5 } }) : raw,
    headers: { 'Content-Type': TYPES[ext] || 'application/octet-stream', ETag: `"${crypto.createHash('md5').update(raw).digest('hex')}"`, ...(zip && { 'Content-Encoding': 'br' }) },
  };
  files.set(name, entry);
  return entry;
}

function cacheControl(name) {
  let value = 'public, max-age=0, must-revalidate';
  for (const rule of config.headers) {
    if (!new RegExp(`^${rule.source}$`).test(name)) continue;
    for (const h of rule.headers) if (h.key === 'Cache-Control') value = h.value;
  }
  return value;
}

http.createServer((req, res) => {
  const name = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  const entry = load(name === '/' || name.startsWith('/join/') ? '/index.html' : name);
  const headers = { 'Cache-Control': cacheControl(name), ...entry?.headers };
  if (!entry) return res.writeHead(404, headers).end();
  if (req.headers['if-none-match'] === headers.ETag) return res.writeHead(304, headers).end();
  res.writeHead(200, { ...headers, 'Content-Length': entry.body.length }).end(entry.body);
}).listen(PORT, '127.0.0.1', () => {
  // Compress everything now, so that the first measured visit does not wait for it.
  for (const f of fs.readdirSync(DIR, { recursive: true })) load('/' + String(f).split(path.sep).join('/'));
  console.log(`ready: ${DIR} on ${PORT}`);
});
