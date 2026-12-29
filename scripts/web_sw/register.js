// scripts/make_web_sw.py puts this into the built index.html.
// Offline support starts only after the game is on screen, so it never slows the first load.
addEventListener('flutter-first-frame', () => setTimeout(async () => {
  if (!('serviceWorker' in navigator)) return;
  const send = (worker) => worker && worker.postMessage({
    type: 'loaded',
    urls: performance.getEntriesByType('resource').map((e) => e.name),
  });
  const reg = await navigator.serviceWorker.register('/flutter_service_worker.js');
  reg.addEventListener('updatefound', () => send(reg.installing));
  send(reg.installing || reg.waiting || reg.active);
}, 5000), { once: true });
