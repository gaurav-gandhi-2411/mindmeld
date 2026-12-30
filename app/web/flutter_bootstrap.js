{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings: with them the loader waits for the service worker before starting the
// app. scripts/web_sw/register.js registers it after the first frame instead.
// index.html then says that the game did not start, and offers to try again.
_flutter.loader.load().catch((err) => {
  console.error(err);
  dispatchEvent(new Event('warmer-failed'));
});
