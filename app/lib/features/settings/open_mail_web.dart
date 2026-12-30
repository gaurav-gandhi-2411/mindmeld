/// Opening a mail app - web (JS or WebAssembly).
library;

import 'package:web/web.dart' as web;

/// Hands [mailto] to the browser in this tab, so that no blank tab is left behind.
bool openMail(String mailto) {
  web.window.location.href = mailto;
  return true;
}
