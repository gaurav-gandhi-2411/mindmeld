/// A guess, a hint and giving up each change the same board and take a moment to save. These tests
/// start one while another is still saving, and check that neither is lost.
///
/// Saving needs real time, which passes only inside [pumpUntil]; so two taps with no pumpUntil
/// between them always overlap.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _date = '2099-01-01';

/// "ocean" is the answer.
DailyPayload _payload(int maxGuesses) {
  const salt = '7ca5996a071e2723';
  String hash(String word) => PayloadCodec.hashWord(word, salt);
  final json = jsonEncode({
    'v': 3,
    'lang': 'en',
    'date': _date,
    'model': 'test',
    'n': 10000,
    'salt': salt,
    'words': {
      hash('ocean'): [1, 65535],
      hash('lake'): [20, 60000],
      hash('river'): [30, 59000],
      hash('reef'): [2, 65000],
    },
    'hints': [
      [8, 'wave'],
      [4, 'shore'],
    ],
    's': 'TbCpaqQ=',
    'clue': 'Salt water',
    'maxGuesses': maxGuesses,
  });
  return PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
}

class _Client extends PayloadClient {
  _Client(this.payload);
  final DailyPayload payload;

  @override
  Future<PayloadResult> fetch(String lang, String date) async =>
      PayloadResult(payload: payload, source: PayloadSource.network);
}

void main() {
  late Directory tmpDir;
  late List<String> ended;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    ended = [];
    SharedPreferences.setMockInitialValues({});
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_race_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> pump(WidgetTester tester, {int maxGuesses = 10}) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: PuzzleScreen(
        lang: 'en',
        date: _date,
        payloadClient: _Client(_payload(maxGuesses)),
        onWin: () => ended.add('win'),
        onLoss: () => ended.add('loss'),
      ),
    ));
    await pumpUntilLoaded(tester);
  }

  Future<void> tapGuess(WidgetTester tester, String word) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Guess'));
    await tester.pump();
  }

  Future<void> tapHint(WidgetTester tester) async {
    await tester.tap(find.textContaining('Hint ('));
    await tester.pump();
  }

  /// Lets everything finish: long enough for several saves, the double-tap lock and the pause
  /// before a result screen.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<(List<String>, List<String>, bool, bool)> saved(WidgetTester tester) async {
    final state =
        (await tester.runAsync(() => AppPersistence.instance.loadDayState(_date, 'en')))!;
    expect(state.hintsUsed, state.revealedHints.length);
    return (
      [for (final g in state.guesses) g.word],
      [for (final h in state.revealedHints) h.word],
      state.won,
      state.gaveUp,
    );
  }

  testWidgets('a hint tapped while a guess is saving keeps the guess', (tester) async {
    await pump(tester);
    await tapGuess(tester, 'lake');
    await tapHint(tester);
    await settle(tester);

    final (guesses, hints, _, _) = await saved(tester);
    expect([guesses, hints], [['lake'], ['wave']]);
    expect(find.textContaining('1/10 · 8 left'), findsOneWidget);
  });

  testWidgets('a hint tapped behind a guess that beats every hint costs nothing', (tester) async {
    await pump(tester);
    await tapGuess(tester, 'reef');
    await tapHint(tester);
    await settle(tester);

    final (guesses, hints, _, _) = await saved(tester);
    expect([guesses, hints], [['reef'], []]);
    expect(find.textContaining('1/10 · 9 left'), findsOneWidget);
    expect(find.text('No closer hint'), findsOneWidget);
  });

  testWidgets('a guess sent while a hint is saving keeps the hint', (tester) async {
    await pump(tester);
    await tapHint(tester);
    await tapGuess(tester, 'lake');
    await settle(tester);

    final (guesses, hints, _, _) = await saved(tester);
    expect([guesses, hints], [['lake'], ['wave']]);
    expect(find.textContaining('1/10 · 8 left'), findsOneWidget);
  });

  testWidgets('a hint tapped while the winning guess is saving does not undo the win',
      (tester) async {
    await pump(tester);
    await tapGuess(tester, 'ocean');
    await tapHint(tester);
    await settle(tester);

    final (guesses, hints, won, gaveUp) = await saved(tester);
    expect([guesses, hints], [['ocean'], []]);
    expect((won, gaveUp), (true, false));
    expect(ended, ['win']);
  });

  testWidgets('one turn left: a hint and a guess together end the game once', (tester) async {
    await pump(tester, maxGuesses: 2);
    await tapGuess(tester, 'lake');
    await settle(tester);
    await tapHint(tester);
    await tapGuess(tester, 'river');
    await settle(tester);

    final (guesses, hints, won, gaveUp) = await saved(tester);
    expect([guesses, hints], [['lake'], ['wave']]);
    expect((won, gaveUp), (false, true));
    expect(ended, ['loss']);
    final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
    expect(stats!.played, 1);
  });

  testWidgets('giving up while a guess is saving keeps the guess', (tester) async {
    await pump(tester);
    await tapGuess(tester, 'lake');
    await settle(tester);
    await tapGuess(tester, 'river');
    await tester.tap(find.text('Give up'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
    await tester.pump();
    await settle(tester);

    final (guesses, _, won, gaveUp) = await saved(tester);
    expect(guesses, ['lake', 'river']);
    expect((won, gaveUp), (false, true));
    expect(ended, ['loss']);
  });

  testWidgets('giving up while the winning guess is saving does not undo the win', (tester) async {
    await pump(tester);
    await tapGuess(tester, 'lake');
    await settle(tester);
    await tapGuess(tester, 'ocean');
    await tester.tap(find.text('Give up'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
    await tester.pump();
    await settle(tester);

    final (_, _, won, gaveUp) = await saved(tester);
    expect((won, gaveUp), (true, false));
    expect(ended, ['win']);
    final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
    expect((stats!.played, stats.wins), (1, 1));
  });

  testWidgets('leaving while the winning guess is saving still records the win', (tester) async {
    await pump(tester);
    await tapGuess(tester, 'ocean');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);

    expect(tester.takeException(), isNull);
    final (guesses, _, won, _) = await saved(tester);
    expect((guesses.single, won), ('ocean', true));
    expect(ended, isEmpty);
    final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
    expect(stats!.wins, 1);
  });
}
