/// Widget tests for the hint flow (acceptance criterion 3, part A):
/// "Hint flow works end-to-end via stub."
///
/// These tests verify:
///   1. Tapping the hint button on a default [PuzzleScreen] (no gate injected)
///      shows no dialog.
///   2. Two quick taps give one hint and use one guess.
///   3. The hint word from the payload appears as a pinned [HintTile] at the
///      top of the list (located by [HintTileKey]) — not a snackbar.
///   4. Second hint has a lower (closer-to-secret) rank than the first.
///   5. Analytics: after hint flow completes, the ring buffer contains a
///      hint_used event.
///   6. Revealed hints persist across store re-instantiation (same sqflite_ffi
///      temp DB, same pattern as the streak persistence test).
///
/// Pump strategy
/// -------------
/// Widget tests run inside fake_async; [WidgetTester.pump(duration)] advances
/// the fake clock instantly without consuming real wall-clock time.
/// The hint button stays locked for [kDoubleTapTimeout] after a hint, so a test
/// that asks for a second hint pumps past it.
/// SQLite I/O (sqflite_common_ffi) runs on OS threads and must be awaited
/// via [tester.runAsync]; a subsequent [pump()] then flushes any resulting
/// [setState] calls.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/guess_tile.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/stubs/analytics_stub.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Builds a gzip-compressed minimal puzzle payload with two hints.
///
/// Hint ranks are ordered so that hint 0 has a higher rank (farther from
/// secret) than hint 1 (closer to secret), verifying progressive improvement.
///
/// [salt] is reused from the known en payload so [hashWord] computes correctly
/// and so [decodeSecret] decodes to "ocean" (the real s field is borrowed too).
///
/// The vocab contains only one word (ocean at rank 1), which is sufficient
/// for testing hint delivery — hints are shown via pinned tiles and do not
/// require the hint word to be in the vocab lookup table.
Uint8List _buildHintPayloadBytes() {
  // Known values from the en/2026-06-12 payload.
  const salt = '7ca5996a071e2723';
  const secretS = 'TbCpaqQ='; // decodes to "ocean" with this salt

  final oceanHash = PayloadCodec.hashWord('ocean', salt);

  // n=10000 satisfies the scorchingFloor (50) and hotFloor (500) clamp guards
  // in bandForRank so that HintTile can compute a colour band for rank 8.
  // n=10 would trigger clamp(50, 10) → ArgumentError (min > max).
  const n = 10000;

  final json = jsonEncode({
    'v': 1,
    'lang': 'en',
    'date': '2099-01-01', // fictional date; avoids collision with real assets
    'model': 'test',
    'n': n,
    'salt': salt,
    'words': {
      oceanHash: [1, 65535],
    },
    // Two hints: rank 8 (far) then rank 4 (closer) — second is lower rank.
    'hints': [
      [8, 'wave'],
      [4, 'shore'],
    ],
    's': secretS,
  });

  return Uint8List.fromList(GZipCodec().encode(utf8.encode(json)));
}

/// [PayloadClient] that returns a pre-built [DailyPayload] without any I/O.
class _PreloadedClient extends PayloadClient {
  _PreloadedClient(this._payload);

  final DailyPayload _payload;

  @override
  Future<PayloadResult> fetch(String lang, String date) => Future.value(
        PayloadResult(
          payload: _payload,
          source: PayloadSource.bundledAsset,
        ),
      );
}

/// Pump the PuzzleScreen until it has finished its async [_load] call.
///
/// Uses [tester.runAsync] to allow the SQLite FFI operations on OS threads,
/// then pumps to flush any resulting [setState] calls.
Future<void> _pumpUntilLoaded(WidgetTester tester) async {
  await pumpUntilLoaded(tester);
}

/// Build and pump the PuzzleScreen with a synthetic hint payload.
Future<void> _pumpPuzzleScreen(
  WidgetTester tester,
  DailyPayload payload,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: PuzzleScreen(
        lang: 'en',
        date: '2099-01-01',
        onWin: () {},
        onLoss: () {},
        payloadClient: _PreloadedClient(payload),
      ),
    ),
  );
  await _pumpUntilLoaded(tester);
}

/// Tap the hint button, wait for the tile, then let the double-tap lock expire.
Future<void> _triggerHint(WidgetTester tester, String buttonLabel) async {
  final shown = find.byType(HintTile).evaluate().length;

  await tester.tap(find.widgetWithText(OutlinedButton, buttonLabel));

  // The tile appears only after the state and both events are written.
  await pumpUntil(tester, () => find.byType(HintTile).evaluate().length > shown, 'the hint to be saved and shown');
  await tester.pump(kDoubleTapTimeout);
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late Directory tmpDir;
  late DailyPayload hintPayload;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    // Decode the synthetic payload once for all tests.
    hintPayload = PayloadCodec.decode(_buildHintPayloadBytes());
  });

  setUp(() async {
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_hint_');
    final dbPath = p.join(tmpDir.path, 'hint_test.db');
    await AppPersistence.instance.init(dbPath: dbPath);
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  // -------------------------------------------------------------------------
  // Payload sanity
  // -------------------------------------------------------------------------

  test('synthetic hint payload has two hints with correct ranks', () {
    expect(hintPayload.hints.length, equals(2));
    expect(hintPayload.hints[0].word, equals('wave'));
    expect(hintPayload.hints[0].rank, equals(8));
    expect(hintPayload.hints[1].word, equals('shore'));
    expect(hintPayload.hints[1].rank, equals(4));

    // Second hint must have a lower (closer-to-secret) rank than the first.
    expect(
      hintPayload.hints[1].rank,
      lessThan(hintPayload.hints[0].rank),
      reason: 'Second hint should be closer to the secret (lower rank)',
    );
  });

  // -------------------------------------------------------------------------
  // Hint button renders
  // -------------------------------------------------------------------------

  testWidgets('hint button is visible after puzzle loads', (tester) async {
    await _pumpPuzzleScreen(tester, hintPayload);

    // The hint button label includes the remaining hint count.
    expect(find.textContaining('Hint'), findsWidgets);
    expect(find.textContaining('2 left'), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // Default screen: hint with no dialog
  // -------------------------------------------------------------------------

  testWidgets(
    'default PuzzleScreen gives a hint with no dialog',
    (tester) async {
      await _pumpPuzzleScreen(tester, hintPayload);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Hint (2 left)'));
      await tester.pump();

      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await pumpUntil(tester, () => find.byType(HintTile).evaluate().length == 1, 'hint 1 to be saved and shown');
      expect(find.byKey(const HintTileKey('wave')), findsOneWidget);
    },
  );

  // -------------------------------------------------------------------------
  // Double tap
  // -------------------------------------------------------------------------

  testWidgets(
    'two quick taps give one hint and use one guess',
    (tester) async {
      await _pumpPuzzleScreen(tester, hintPayload);

      // Two taps in the same frame.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Hint (2 left)'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Hint (2 left)'), warnIfMissed: false);
      await pumpUntil(tester, () => find.byType(HintTile).evaluate().isNotEmpty, 'hint 1 to be saved and shown');

      // A late second tap: the hint is already on screen.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Hint (1 left)'), warnIfMissed: false);
      // Give a wrongly accepted tap the time to save and show its hint.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(find.byType(HintTile), findsOneWidget);
      final state = await tester.runAsync(
        () => AppPersistence.instance.loadDayState('2099-01-01', 'en'),
      );
      expect(state!.hintsUsed, equals(1));
      final events = await tester.runAsync(
        () => AppPersistence.instance.exportAnalyticsBuffer(),
      );
      expect(
        events!.where((e) => e['event_name'] == AnalyticsEvent.hintUsed),
        hasLength(1),
      );
    },
  );

  // -------------------------------------------------------------------------
  // Second hint has lower (closer) rank — both tiles visible simultaneously
  // -------------------------------------------------------------------------

  testWidgets(
    'second hint has a lower rank than first hint (progressively closer)',
    (tester) async {
      await _pumpPuzzleScreen(tester, hintPayload);

      // Structural assertion on the payload itself.
      final firstRank = hintPayload.hints[0].rank;
      final secondRank = hintPayload.hints[1].rank;
      expect(secondRank, lessThan(firstRank));

      // ── First hint ──
      await _triggerHint(tester, 'Hint (2 left)');

      // Pinned tile for hint 1 ("wave", rank 8).
      expect(find.byKey(const HintTileKey('wave')), findsOneWidget);
      expect(find.text('#8'), findsOneWidget);

      // ── Second hint ──
      await _triggerHint(tester, 'Hint (1 left)');

      // Both tiles must now be visible simultaneously (pinned section stacks).
      expect(find.byKey(const HintTileKey('wave')), findsOneWidget);
      expect(find.byKey(const HintTileKey('shore')), findsOneWidget);

      // Rank labels for both hints.
      expect(find.text('#8'), findsOneWidget);
      expect(find.text('#4'), findsOneWidget);

      // "shore" (rank 4) is closer — its tile is rendered above "wave" (rank 8)
      // because pinnedHints are sorted ascending by rank in the UI.
      final shorePos = tester.getTopLeft(find.byKey(const HintTileKey('shore')));
      final wavePos = tester.getTopLeft(find.byKey(const HintTileKey('wave')));
      expect(
        shorePos.dy,
        lessThan(wavePos.dy),
        reason: '"shore" (rank 4) must appear above "wave" (rank 8) in the pinned section',
      );
    },
  );

  // -------------------------------------------------------------------------
  // Analytics ring buffer contains hint_used after hint flow
  // -------------------------------------------------------------------------

  testWidgets(
    'after hint flow the analytics ring buffer contains a hint_used event',
    (tester) async {
      await _pumpPuzzleScreen(tester, hintPayload);

      // Trigger the hint flow.
      await _triggerHint(tester, 'Hint (2 left)');

      // Query the analytics ring buffer directly via the persistence API.
      // exportAnalyticsBuffer() queries the same SQLite DB used during the test.
      final List<Map<String, dynamic>> events = await tester.runAsync(() async {
        return AppPersistence.instance.exportAnalyticsBuffer();
      }) ?? [];

      final hintEvents = events
          .where((e) => e['event_name'] == AnalyticsEvent.hintUsed)
          .toList();

      expect(
        hintEvents,
        isNotEmpty,
        reason: 'At least one hint_used event must be logged after hint flow',
      );

      // The logged event should record the hint index (0-based) and rank.
      final firstHintEvent = hintEvents.first;
      final props = jsonDecode(firstHintEvent['props_json'] as String)
          as Map<String, dynamic>;
      expect(props['hint_index'], equals(0));
      expect(props['hint_rank'], equals(8)); // first hint rank
    },
  );

  // -------------------------------------------------------------------------
  // Revealed hints persist across store re-instantiation
  // -------------------------------------------------------------------------

  test('revealed hints survive store close and re-open (persistence)', () async {
    // Save a DayState with one revealed hint directly via the persistence API.
    final stateWithHint = DayState(
      date: '2099-01-01',
      lang: 'en',
      guesses: [],
      hintsUsed: 1,
      won: false,
      gaveUp: false,
      revealedHints: [const RevealedHint(rank: 8, word: 'wave')],
    );

    await AppPersistence.instance.saveDayState(stateWithHint);

    // Re-open the same DB file by closing and resetting the singleton.
    final dbPath = p.join(tmpDir.path, 'hint_test.db');
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await AppPersistence.instance.init(dbPath: dbPath);

    // Load the state back and verify the revealed hint survived.
    final loaded = await AppPersistence.instance.loadDayState('2099-01-01', 'en');

    expect(loaded, isNotNull);
    expect(loaded!.revealedHints.length, equals(1));
    expect(loaded.revealedHints.first.word, equals('wave'));
    expect(loaded.revealedHints.first.rank, equals(8));
  });
}
