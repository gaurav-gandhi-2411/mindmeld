import 'dart:async';

/// Starts Firebase once, however many screens ask for it at the same time.
///
/// The Firebase app exists before the saved sign-in has been restored, and a second start during
/// the first one fails. So everyone waits for the same start, and [isReady] is false until it ends.
class FirebaseLoader {
  FirebaseLoader({
    required this._start,
    required this._alreadyStarted,
    required this._timeout,
  });

  final Future<bool> Function() _start;

  /// True if other code (main.dart, for analytics) has started Firebase.
  final bool Function() _alreadyStarted;
  final Duration _timeout;

  Future<bool>? _running;
  bool _done = false;

  bool get isReady => _done || (_running == null && _alreadyStarted());

  /// Returns false on failure or after the timeout; never throws. The next call then tries again.
  Future<bool> load() async {
    if (_done) return true;
    final running = _running ??= _run().timeout(_timeout, onTimeout: () => false);
    final ok = await running;
    // Also after a timeout: when a script fails to download, the web plugin never finishes.
    if (identical(_running, running)) _running = null;
    return ok || _done;
  }

  Future<bool> _run() async {
    try {
      if (await _start()) _done = true; // counts even if it comes after the timeout
      return _done;
    } catch (_) {
      return false;
    }
  }
}
