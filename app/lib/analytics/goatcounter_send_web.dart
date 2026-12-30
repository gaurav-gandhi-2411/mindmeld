import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Fire and forget: no cookies, no referrer, and a failure (offline, blocked) goes nowhere.
void sendGoatCounterHit(Uri url) {
  try {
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
