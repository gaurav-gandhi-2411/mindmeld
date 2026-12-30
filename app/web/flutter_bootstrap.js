{{flutter_js}}
{{flutter_build_config}}

// No serviceWorkerSettings: with them the loader waits for the service worker before starting the
// app. scripts/web_sw/register.js registers it after the first frame instead.
_flutter.loader.load();
