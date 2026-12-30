/// Cookie-free, identifier-free event counts, sent to GoatCounter. Off until a site code is set in
/// [AppConfig.goatCounterCode]; see docs/analytics.md.
///
/// GoatCounter's own script is not loaded: each event is one GET to its `/count` endpoint.
library;

import 'dart:math';

import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/analytics/goatcounter_send_stub.dart'
    // ignore: uri_does_not_exist
    if (dart.library.js_interop) 'package:mindmeld/analytics/goatcounter_send_web.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/stubs/analytics_stub.dart' show AnalyticsEvent;

/// The URL events go to for [code], or null when analytics are off.
///
/// A site code means `https://CODE.goatcounter.com/count`. A local URL is taken as the whole
/// endpoint, for tests. Anything else is off.
String? goatCounterEndpoint(String code) {
  if (code.startsWith('http://127.0.0.1:') || code.startsWith('http://localhost:')) return code;
  if (!RegExp(r'^[a-z0-9-]+$').hasMatch(code)) return null;
  return 'https://$code.goatcounter.com/count';
}

/// Turns app events into GoatCounter paths.
///
/// Only the language, the win/loss outcome and the guess count can reach a path: every other
/// property is ignored, so a new one cannot leak out.
class GoatCounter {
  GoatCounter({required this.endpoint, this.send = sendGoatCounterHit});

  /// Null when analytics are off.
  final String? endpoint;
  final void Function(Uri url) send;

  /// Events already sent that count once per page load.
  final Set<String> _sent = {};
  final Random _random = Random();

  /// [inner] unchanged when off, else an exporter that also counts its events here.
  AnalyticsExporter wrap(AnalyticsExporter inner) =>
      endpoint == null ? inner : _CountingExporter(inner, this);

  /// A normal pageview, once per page load.
  void visit(String lang) {
    if (AppConfig.supportedLangs.contains(lang) && _sent.add('visit')) {
      _hit('visit', lang, isEvent: false, everyTime: false);
    }
  }

  /// Counts the app event [name], if it is one of those reported.
  void track(String name, [Map<String, dynamic>? props]) {
    final lang = props?['lang'];
    if (lang is! String || !AppConfig.supportedLangs.contains(lang)) return;
    switch (name) {
      case AnalyticsEvent.guessMade:
        // 'mode' is 'tutorial', 'daily' (today's puzzle) or 'other' (archive, practice, packs).
        final mode = props?['mode'];
        if (mode != 'tutorial' && mode != 'daily') return;
        if (_sent.add('first-guess')) _hit('first-guess', lang, everyTime: false);
        // The saved guess list survives reloads, so this is once a day.
        if (mode == 'daily' && props?['guess_number'] == 1) _hit('daily-started', lang);
      case AnalyticsEvent.graduatedToDaily:
        // Fired when the finished tutorial is left, which happens once: skipping fires another.
        if (_sent.add('tutorial-finished')) _hit('tutorial-finished', lang);
      // Logged for today's puzzle only. The count includes hints, as on screen.
      case AnalyticsEvent.win || AnalyticsEvent.loss:
        final guesses = props?['guesses_used'];
        if (guesses is int) _hit('daily-finished', lang, suffix: '/$name/$guesses');
      case AnalyticsEvent.shareTapped:
        _hit('share', lang);
      case AnalyticsEvent.nudgeShown:
        _hit('nudge', lang);
      case AnalyticsEvent.notInWordList:
        _hit('not-in-list', lang);
    }
  }

  void _hit(
    String event,
    String lang, {
    String suffix = '',
    bool isEvent = true,
    bool everyTime = true,
  }) {
    final base = endpoint;
    if (base == null) return;
    try {
      send(Uri.parse(base).replace(queryParameters: {
        'p': '$event/$lang$suffix',
        't': event,
        if (isEvent) 'e': 'true', // not a pageview
        // Without ns (no sessions) GoatCounter counts a path once per visitor per 8 hours, so that
        // first guesses compare with visits even when the page is reloaded.
        if (everyTime) 'ns': '1',
        'rnd': '${_random.nextInt(0x7fffffff)}',
      }));
    } catch (_) {
      // Counting must never disturb the game.
    }
  }
}

/// The app's counter; one per page load, so the once-only events hold across screens.
final GoatCounter goatCounter =
    GoatCounter(endpoint: goatCounterEndpoint(AppConfig.goatCounterCode));

class _CountingExporter implements AnalyticsExporter {
  const _CountingExporter(this._inner, this._counter);

  final AnalyticsExporter _inner;
  final GoatCounter _counter;

  @override
  Future<void> logEvent(String name, [Map<String, dynamic>? props]) {
    _counter.track(name, props);
    return _inner.logEvent(name, props);
  }

  @override
  Future<void> recordError(Object error, StackTrace? stack, {bool fatal = false}) =>
      _inner.recordError(error, stack, fatal: fatal);

  @override
  Future<void> init() => _inner.init();

  @override
  Future<void> onResume() => _inner.onResume();
}
