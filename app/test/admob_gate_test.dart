/// Unit tests for [AdMobRewardedGate] with injected [AdLoader].
///
/// These tests run as pure host (dart vm) tests — no Flutter platform channel,
/// no google_mobile_ads native code.  The production SDK is kept behind the
/// [AdLoader] injection point so tests can exercise both paths without any
/// real ad infrastructure.
///
///   Test 1 — loader throws → gate grants the hint → resolves granted=true,
///             fallback=true; no ad_watched event, since no ad was shown.
///
///   Test 2 — loader returns [FakeLoadedAd(rewarded: true)] → gate resolves
///             granted=true, fallback=false; analytics contains ad_watched
///             with fallback=false.
///
///   An ad closed before the reward logs fallback=true; one that fails to
///   show logs nothing.
///
/// Both tests use `testWidgets` because [AdMobRewardedGate.requestHint]
/// requires a [BuildContext]. A minimal [MaterialApp] is pumped to supply the
/// context.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/ads/rewarded_ad_service.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/stubs/analytics_stub.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

late Directory _tmpDir;

/// A loaded ad that cannot be put on screen.
class _UnshowableAd implements LoadedAdHandle {
  const _UnshowableAd();

  @override
  Future<bool> show() async => throw Exception('show failed');
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    AppPersistence.resetForTest();
    _tmpDir = await Directory.systemTemp.createTemp('mindmeld_gate_');
    await AppPersistence.instance.init(
      dbPath: p.join(_tmpDir.path, 'gate_test.db'),
    );
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await _tmpDir.delete(recursive: true);
  });

  // -------------------------------------------------------------------------
  // Test 1: loader throws → free hint
  // -------------------------------------------------------------------------

  testWidgets(
    'AdMobRewardedGate: loader throws → grants the hint with no dialog, '
    'resolves granted=true fallback=true, logs no ad_watched',
    (tester) async {
      // Inject a loader that always throws (simulates "no fill" / timeout).
      final gate = AdMobRewardedGate(
        adLoader: (_) async => throw Exception('no fill'),
      );

      // Pump a minimal app to obtain a BuildContext.
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(builder: (ctx) {
              capturedCtx = ctx;
              return const SizedBox.shrink();
            }),
          ),
        ),
      );
      await tester.pump();

      HintGateResult? result;
      unawaited(gate.requestHint(capturedCtx).then((r) => result = r));
      // The first pump delivers the load error, the second builds anything the gate pushed.
      await tester.pump();
      await tester.pump();

      // Checked while the request is in flight: nothing is put in front of the player.
      expect(find.byType(Dialog), findsNothing);

      await pumpUntil(tester, () => result != null, 'the gate to answer');

      // Gate must report: hint granted, came from fallback.
      expect(result!.granted, isTrue);
      expect(result!.fallback, isTrue);

      final events = await tester.runAsync(() async {
        return AppPersistence.instance.exportAnalyticsBuffer();
      }) ?? [];

      expect(events.where((e) => e['event_name'] == AnalyticsEvent.adWatched), isEmpty,
          reason: 'no ad was shown');
    },
  );

  // -------------------------------------------------------------------------
  // Test 2: loader returns rewarding ad → happy path
  // -------------------------------------------------------------------------

  testWidgets(
    'AdMobRewardedGate: fake ad rewards immediately → '
    'granted=true fallback=false, logs ad_watched with fallback=false',
    (tester) async {
      // Inject a loader that returns a FakeLoadedAd that immediately rewards.
      final gate = AdMobRewardedGate(
        adLoader: (_) async => const FakeLoadedAd(rewarded: true),
      );

      // Pump a minimal app to obtain a BuildContext.
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(builder: (ctx) {
              capturedCtx = ctx;
              return const SizedBox.shrink();
            }),
          ),
        ),
      );
      await tester.pump();

      // The gate shows no UI of its own — just await the result.
      late HintGateResult result;
      await tester.runAsync(() async {
        result = await gate.requestHint(capturedCtx);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();

      // Gate must report: hint granted, NOT from fallback.
      expect(result.granted, isTrue);
      expect(result.fallback, isFalse);

      // Analytics ring buffer must contain an ad_watched event with fallback=false.
      final events = await tester.runAsync(() async {
        return AppPersistence.instance.exportAnalyticsBuffer();
      }) ?? [];

      final adWatchedEvents = events
          .where((e) => e['event_name'] == AnalyticsEvent.adWatched)
          .toList();

      expect(adWatchedEvents, isNotEmpty,
          reason: 'ad_watched must be logged after successful gate pass');

      final props = jsonDecode(
        adWatchedEvents.first['props_json'] as String,
      ) as Map<String, dynamic>;
      expect(props['fallback'], isFalse,
          reason: 'fallback=false expected when ad loads and rewards');
    },
  );

  for (final (name, handle, logged) in [
    ('closed before the reward', const FakeLoadedAd(rewarded: false), [true]),
    ('that fails to show', const _UnshowableAd(), <bool>[]),
  ]) {
    testWidgets('an ad $name still grants the hint; ad_watched fallback: $logged',
        (tester) async {
      final gate = AdMobRewardedGate(adLoader: (_) async => handle);
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(builder: (ctx) {
            capturedCtx = ctx;
            return const SizedBox.shrink();
          }),
        ),
      );

      final result = await tester.runAsync(() => gate.requestHint(capturedCtx));
      final events =
          await tester.runAsync(AppPersistence.instance.exportAnalyticsBuffer) ?? [];

      expect(result!.granted, isTrue);
      expect(result.fallback, isTrue);
      expect([
        for (final e in events)
          if (e['event_name'] == AnalyticsEvent.adWatched)
            (jsonDecode(e['props_json'] as String) as Map)['fallback'],
      ], logged);
    });
  }

  // -------------------------------------------------------------------------
  // Factory: ads off → hint granted at once
  // -------------------------------------------------------------------------

  testWidgets('buildHintGate with ads off grants at once with no dialog', (tester) async {
    // AppConfig.adsEnabled is false in test builds (no dart-define).
    final gate = buildHintGate();
    expect(gate, isNot(isA<AdMobRewardedGate>()));

    late BuildContext capturedCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(builder: (ctx) {
          capturedCtx = ctx;
          return const SizedBox.shrink();
        }),
      ),
    );

    // Resolves without the fake clock being advanced.
    HintGateResult? result;
    unawaited(gate.requestHint(capturedCtx).then((r) => result = r));
    await tester.pump();

    expect(result?.granted, isTrue);
    expect(find.byType(Dialog), findsNothing);
  });
}
