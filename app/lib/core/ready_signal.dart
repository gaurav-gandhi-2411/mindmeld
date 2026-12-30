/// Tells the page that the first real screen is up, so that it can take down the loading screen
/// drawn by web/index.html.
library;

import 'package:flutter/widgets.dart';
// dart.library.js_interop, not dart.library.html: the latter is false under --wasm.
import 'package:mindmeld/core/ready_stub.dart'
    // ignore: uri_does_not_exist
    if (dart.library.js_interop) 'package:mindmeld/core/ready_web.dart';

/// Where the signal goes. Tests replace it to count the calls.
@visibleForTesting
VoidCallback appReadySink = dispatchAppReady;

bool _signalled = false;

/// Call when a screen has something to show (content or an error, never a spinner). Only the
/// first call per app run does anything; the signal is sent after that screen's frame is built.
void signalAppReady() {
  if (_signalled) return;
  _signalled = true;
  WidgetsBinding.instance.addPostFrameCallback((_) => appReadySink());
}

/// Lets the next [signalAppReady] send again.
@visibleForTesting
void resetAppReady() {
  _signalled = false;
  appReadySink = dispatchAppReady;
}
