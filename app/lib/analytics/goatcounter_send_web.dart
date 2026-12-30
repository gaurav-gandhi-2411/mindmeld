import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Fire and forget: no cookies, no referrer, and a failure (offline, blocked) goes nowhere.
void sendGoatCounterHit(Uri url) {
  try {
    if (url.scheme == 'https' && _isOurOwn()) return;
    web.window
        .fetch(
          url.toString().toJS,
          web.RequestInit(
            method: 'GET',
            mode: 'no-cors',
            credentials: 'omit',
            referrerPolicy: 'no-referrer',
            cache: 'no-store',
            keepalive: true, // still sent if the tab closes right after
          ),
        )
        .toDart
        .ignore();
  } catch (_) {}
}

/// Our scripted checks of the live site, and local builds, are not players.
bool _isOurOwn() =>
    web.window.navigator.webdriver ||
    const {'localhost', '127.0.0.1'}.contains(web.window.location.hostname);
