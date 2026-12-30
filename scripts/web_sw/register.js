// scripts/make_web_sw.py puts this into the built index.html.
// Offline support starts only after the game is on screen, so it never slows the first load.
addEventListener('flutter-first-frame', () => setTimeout(async () => {
  const sw = navigator.serviceWorker;
  if (!sw) return;
  const send = (worker) => worker && worker.postMessage({
    type: 'loaded',
    urls: performance.getEntriesByType('resource').map((e) => e.name),
  });
  send(sw.controller); // now: register() can take many seconds on a repeat visit
  const reg = await sw.register('/flutter_service_worker.js');
  reg.addEventListener('updatefound', () => send(reg.installing));
  send(reg.installing || reg.waiting || (sw.controller ? null : reg.active));
}, 5000), { once: true });
