/// A hint is always closer than anything the player already has, and nothing is charged when the
/// puzzle has no such hint.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/hints.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/guess_tile.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _date = '2099-03-01';
const _capLabel = 'No more hints today';
const _noneLine = 'No hint is closer than what you already have.';

/// The ranks of a published file, farthest first, with its repeated entry near the end.
const _ladder = [
  (rank: 1000, word: 'h1000'),
  (rank: 750, word: 'h750'),
  (rank: 500, word: 'h500'),
  (rank: 300, word: 'h300'),
  (rank: 200, word: 'h200'),
  (rank: 100, word: 'h100'),
  (rank: 50, word: 'h50'),
  (rank: 25, word: 'h25'),
  (rank: 10, word: 'h10'),
  (rank: 5, word: 'h5'),
  (rank: 5, word: 'h5'),
  (rank: 2, word: 'h2'),
];

/// Guessable words and their ranks. "ocean" is the answer.
const _vocab = {
  'ocean': 1,
  'reef': 2,
  'pier': 6,
  'lake': 200,
  'hill': 600,
  'rock': 5000,
};

DailyPayload _payload() {
  const salt = '7ca5996a071e2723';
  final json = jsonEncode({
    'v': 3,
    'lang': 'en',
    'date': _date,
    'model': 'test',
    'n': 10000,
    'salt': salt,
    'words': {
      for (final e in _vocab.entries) PayloadCodec.hashWord(e.key, salt): [e.value, 60000],
    },
    'hints': [
      for (final h in _ladder) [h.rank, h.word],
    ],
    's': 'TbCpaqQ=',
    'maxGuesses': 20,
  });
  return PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
}

class _Client extends PayloadClient {
  PayloadResult get _result => PayloadResult(payload: _payload(), source: PayloadSource.network);

  @override
  Future<PayloadResult> fetch(String lang, String date) async => _result;

  @override
  Future<PayloadResult> fetchPack(String packId, int idx, String lang) async => _result;
}

Guess _guess(String word, int rank) =>
    Guess(word: word, rank: rank, similarity: 0, band: bandForRank(rank, 10000));

List<String> _words({
  List<({int rank, String word})> hints = _ladder,
  List<Guess> guesses = const [],
  List<RevealedHint> revealed = const [],
  String answer = 'ocean',
  String lang = 'en',
}) =>
    [
      for (final h in usefulHints(
        hints: hints,
        guesses: guesses,
        revealed: revealed,
        answer: answer,
        lang: lang,
      ))
        h.word,
    ];

void main() {
  group('usefulHints', () {
    test('with no guesses, every hint once, farthest first', () {
      expect(_words(), [
        'h1000', 'h750', 'h500', 'h300', 'h200', 'h100', 'h50', 'h25', 'h10', 'h5', 'h2', //
      ]);
    });

    test('only hints strictly closer than the best guess', () {
      final words = _words(guesses: [_guess('rock', 5000), _guess('lake', 200)]);
      expect(words, ['h100', 'h50', 'h25', 'h10', 'h5', 'h2']);
    });

    test('only hints strictly closer than the closest hint shown', () {
      final words = _words(revealed: const [RevealedHint(rank: 25, word: 'h25')]);
      expect(words, ['h10', 'h5', 'h2']);
    });

    test('none when the best guess is as close as the closest hint', () {
      expect(_words(guesses: [_guess('reef', 2)]), isEmpty);
    });

    test('never the answer or rank 1, even if a file held them', () {
      final words = _words(
        hints: const [(rank: 30, word: 'Ocean'), (rank: 1, word: 'sea'), (rank: 8, word: 'wave')],
      );
      expect(words, ['wave']);
    });

    test('never the answer in another Hinglish spelling', () {
      final words = _words(
        hints: const [(rank: 30, word: 'paani'), (rank: 8, word: 'nadi')],
        answer: 'pani',
        lang: 'hi-en',
      );
      expect(words, ['nadi']);
    });

    test('skips a word already guessed', () {
      final words = _words(
        hints: const [(rank: 30, word: 'wave'), (rank: 8, word: 'shore')],
        guesses: [_guess('wave', 40)],
      );
      expect(words, ['shore']);
    });

    test('of two words at one rank, only the first: the second would be no closer', () {
      final words = _words(
        hints: const [(rank: 8, word: 'wave'), (rank: 8, word: 'tide'), (rank: 3, word: 'shore')],
      );
      expect(words, ['wave', 'shore']);
    });
  });

  group('the hint button', () {
    late Directory tmpDir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      AppPersistence.resetForTest();
      tmpDir = await Directory.systemTemp.createTemp('mindmeld_hints_');
      await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
    });

    tearDown(() async {
      await AppPersistence.instance.close();
      AppPersistence.resetForTest();
      await tmpDir.delete(recursive: true);
    });

    Future<void> pump(
      WidgetTester tester, {
      List<Guess> guesses = const [],
      List<String> shown = const [],
      bool isPractice = false,
      String? packId,
      bool gaveUp = false,
    }) async {
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (guesses.isNotEmpty || shown.isNotEmpty) {
        await tester.runAsync(
          () => AppPersistence.instance.saveDayState(DayState(
            date: _date,
            lang: 'en',
            guesses: guesses,
            hintsUsed: shown.length,
            won: false,
            gaveUp: gaveUp,
            revealedHints: [
              for (final word in shown)
                RevealedHint(rank: _ladder.firstWhere((h) => h.word == word).rank, word: word),
            ],
          )),
        );
      }
      await tester.pumpWidget(MaterialApp(
        home: PuzzleScreen(
          lang: 'en',
          date: _date,
          onWin: () {},
          onLoss: () {},
          payloadClient: _Client(),
          isPractice: isPractice,
          packId: packId,
          packIdx: packId == null ? null : 1,
        ),
      ));
      await pumpUntilLoaded(tester);
    }

    Future<void> takeHint(WidgetTester tester, String word) async {
      await tester.tap(find.textContaining('Hint ('));
      await pumpUntil(
        tester,
        () => find.byKey(HintTileKey(word)).evaluate().isNotEmpty,
        'the hint $word',
      );
      await tester.pump(kDoubleTapTimeout);
    }

    OutlinedButton button(WidgetTester tester, String label) =>
        tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label));

    testWidgets('with no guesses, starts at the farthest hint', (tester) async {
      await pump(tester);
      expect(find.text('Hint (5 left)'), findsOneWidget);
      await takeHint(tester, 'h1000');
      expect(find.text('Hint (4 left)'), findsOneWidget);
    });

    testWidgets('gives the next hint closer than the best guess', (tester) async {
      await pump(tester, guesses: [_guess('hill', 600)]);
      await takeHint(tester, 'h500');
      expect(find.byType(HintTile), findsOneWidget);
    });

    testWidgets('a guess inside the closest hint: says so and charges nothing', (tester) async {
      await pump(tester, guesses: [_guess('reef', 2)]);

      expect(button(tester, 'No closer hint').onPressed, isNull);
      expect(find.text(_noneLine), findsOneWidget);
      await tester.tap(find.text('No closer hint'), warnIfMissed: false);
      await tester.pump();

      final state =
          await tester.runAsync(() => AppPersistence.instance.loadDayState(_date, 'en'));
      expect((state!.hintsUsed, state.guesses.length), (0, 1));
      expect(find.textContaining('1/20 · 19 left'), findsOneWidget);
    });

    testWidgets('after the game the message is gone', (tester) async {
      await pump(tester, guesses: [_guess('reef', 2)], gaveUp: true);

      expect(find.text('View result'), findsOneWidget);
      expect(find.text(_noneLine), findsNothing);
    });

    testWidgets('all five used: today\'s limit, without the other message', (tester) async {
      await pump(tester, shown: ['h1000', 'h750', 'h500', 'h300', 'h200']);

      expect(button(tester, _capLabel).onPressed, isNull);
      expect(find.text(_noneLine), findsNothing);
    });

    testWidgets('fewer than five closer hints: the repeated one is given once', (tester) async {
      await pump(tester, guesses: [_guess('pier', 6)]);

      expect(find.text('Hint (2 left)'), findsOneWidget);
      await takeHint(tester, 'h5');
      expect(find.text('Hint (1 left)'), findsOneWidget);
      await takeHint(tester, 'h2');

      expect(find.byType(HintTile), findsNWidgets(2));
      expect(button(tester, 'No closer hint').onPressed, isNull);
      expect(find.text(_noneLine), findsOneWidget);
    });

    testWidgets('a saved game with hints already shown goes on from the closest', (tester) async {
      await pump(tester, shown: ['h1000', 'h750', 'h500'], guesses: [_guess('rock', 5000)]);

      expect(find.text('Hint (2 left)'), findsOneWidget);
      await takeHint(tester, 'h300');
      expect(find.byType(HintTile), findsNWidgets(4));
    });

    testWidgets('practice puzzles choose hints the same way', (tester) async {
      await pump(tester, isPractice: true);
      await tester.enterText(find.byType(TextField), 'lake');
      await tester.tap(find.text('Guess'));
      await pumpUntil(tester, () => find.textContaining('1/20').evaluate().isNotEmpty, 'the guess');

      await takeHint(tester, 'h100');
      expect(find.byType(HintTile), findsOneWidget);
    });

    testWidgets('pack puzzles choose hints the same way', (tester) async {
      await pump(tester, packId: 'animals');
      await tester.enterText(find.byType(TextField), 'lake');
      await tester.tap(find.text('Guess'));
      await pumpUntil(tester, () => find.textContaining('1/20').evaluate().isNotEmpty, 'the guess');

      await takeHint(tester, 'h100');
      expect(find.byType(HintTile), findsOneWidget);
    });
  });
}
