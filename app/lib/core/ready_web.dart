/// Web half of ready_signal.dart: sends the DOM event that web/index.html waits for.
library;

import 'package:web/web.dart' as web;

void dispatchAppReady() {
  web.window.dispatchEvent(web.Event('warmer-ready'));
}
