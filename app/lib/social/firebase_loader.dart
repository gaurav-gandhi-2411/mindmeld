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

  /// Returns false on failure or after the timeout; never throws. A start that is merely slow keeps
  /// going, and the next call waits for it. A failed one is tried again.
  Future<bool> load() async {
    if (_done) return true;
    return (_running ??= _run()).timeout(_timeout, onTimeout: () => false);
  }

  Future<bool> _run() async {
    // Let load() store this future before _start can finish.
    await Future<void>.value();
    try {
      return _done = await _start();
    } catch (_) {
      return false;
    } finally {
      _running = null;
    }
  }
}
