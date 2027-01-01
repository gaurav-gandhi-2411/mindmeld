/// A replayed past puzzle ends on its result screen and counts towards nothing; a puzzle that
/// cannot load says so in plain words; a finished puzzle needs no second download.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/packs.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/archive/archive_screen.dart';
import 'package:mindmeld/features/packs/pack_puzzle_list_screen.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _date = ArchiveScreen.startDate;

const _pack = Pack(
  id: 'bollywood',
  title: {'en': 'Bollywood'},
  tagline: {'en': 'Films'},
  free: true,
  status: 'live',
  accent: Colors.amber,
  accentDark: Colors.brown,
  icon: 'movie',
  langs: ['en'],
  count: 1,
);

/// "ocean" is the answer, "sea" is rank 2.
DailyPayload _payload() {
  const salt = '7ca5996a071e2723';
  final ocean = PayloadCodec.hashWord('ocean', salt);
  final sea = PayloadCodec.hashWord('sea', salt);
  final json = '''{
    "v":3,"lang":"en","date":"$_date",
    "model":"test","n":10000,"salt":"$salt",
    "words":{"$ocean":[1,65535],"$sea":[2,60000]},
    "hints":[[2,"sea"]],
    "s":"TbCpaqQ=",
    "clue":"Salt water",
    "parGuesses":3,
    "maxGuesses":10
  }''';
  return PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
}

/// Serves the puzzle [serves] times and then fails, as when the connection drops.
class _Client extends PayloadClient {
  _Client({this.serves = 1000, this.failures = 0});
  int serves;
  int failures;

  PayloadResult _next() {
    if (failures > 0 || serves == 0) {
      if (failures > 0) failures--;
      throw Exception('Unable to load asset: "assets/payloads/en/secret-path.json.gz"');
    }
    serves--;
    return PayloadResult(payload: _payload(), source: PayloadSource.network);
  }

  @override
  Future<PayloadResult> fetch(String lang, String date) async => _next();

  @override
  Future<PayloadResult> fetchPack(String packId, int idx, String lang) async => _next();

  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async => {_date};
}

class _FailOnceCatalog extends PackCatalog {
  bool _failed = false;

  @override
  Future<PackManifestResult> fetch() async {
    if (!_failed) {
      _failed = true;
      throw Exception('Unable to load asset: "assets/payloads/packs/secret-path.json"');
    }
    return const PackManifestResult(
      manifest: PackManifest(v: 1, packs: [_pack]),
      source: PackManifestSource.network,
    );
  }
}

void main() {
  late Directory tmpDir;
  String? copied;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    copied = null;
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_practice_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.pumpWidget(MaterialApp(home: screen));
    await pumpUntilLoaded(tester);
  }

  Future<void> waitFor(WidgetTester tester, String text) => pumpUntil(
      tester, () => find.textContaining(text).evaluate().isNotEmpty, 'the text "$text"');

  Future<void> open(WidgetTester tester, String row) async {
    await tester.tap(find.text(row));
    await tester.pump();
    await waitFor(tester, 'Your guess');
    await tester.pumpAndSettle();
  }

  Future<void> guess(WidgetTester tester, String word) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Guess'));
    await tester.pump();
  }

  Future<void> win(WidgetTester tester) async {
    await guess(tester, 'ocean');
    // Not by text alone: the winning guess on the board is labelled "You got it!" too.
    final title = find.widgetWithText(AppBar, 'You got it!');
    await pumpUntil(tester, () => title.evaluate().isNotEmpty, 'the win screen');
    await tester.pumpAndSettle();
  }

  Future<void> giveUp(WidgetTester tester) async {
    await guess(tester, 'sea');
    await waitFor(tester, 'Give up');
    await tester.tap(find.text('Give up'));
    await tester.pumpAndSettle();
    expect(find.text('The word will be revealed.'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
    await tester.pump();
    await waitFor(tester, 'Better luck next time');
    await tester.pumpAndSettle();
  }

  Future<String> share(WidgetTester tester) async {
    await tester.tap(find.text('Copy & Share'));
    await pumpUntil(tester, () => copied != null, 'the copied text');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    return copied!;
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, 'Back'));
    await tester.pumpAndSettle();
  }

  for (final won in [true, false]) {
    testWidgets('a practice ${won ? 'win' : 'loss'} shows its result and counts towards nothing',
        (tester) async {
      await pump(tester, ArchiveScreen(lang: 'en', today: DateTime.now(), payloadClient: _Client()));
      await open(tester, 'Puzzle #1');
      won ? await win(tester) : await giveUp(tester);

      expect(find.text('OCEAN'), findsOneWidget);
      expect(find.textContaining('Practice Puzzle #1'), findsOneWidget);
      final text = await share(tester);
      expect(text, startsWith('Warmer · Practice #1 (English)'));
      expect(text, isNot(contains('streak')));

      await back(tester);
      expect(find.widgetWithText(AppBar, 'Practice'), findsOneWidget);

      // A reopened day leads to the same result, no longer called practice: the saved state does
      // not say whether it was the daily game.
      await tester.tap(find.text('Puzzle #1'));
      await tester.pump();
      await waitFor(tester, 'View result');
      await tester.pumpAndSettle();
      await tester.tap(find.text('View result'));
      await tester.pump();
      await waitFor(tester, 'OCEAN');
      await tester.pumpAndSettle();
      expect(find.textContaining('Practice Puzzle'), findsNothing);
      await back(tester);
      expect(find.widgetWithText(AppBar, 'Practice'), findsOneWidget);

      final db = AppPersistence.instance;
      final stats = await tester.runAsync(() => db.loadStats('en'));
      expect((stats!.played, stats.currentStreak), (0, 0));
      final events = await tester.runAsync(db.exportAnalyticsBuffer);
      final names = events!.map((e) => e['event_name']).toSet();
      expect(names.intersection({'puzzle_started', 'win', 'loss', 'puzzle_completed'}), isEmpty);
    });
  }

  for (final mode in ['daily', 'practice', 'pack']) {
    testWidgets('$mode: the clue and the hint cap are worded for it', (tester) async {
      final hints = [
        for (var i = 0; i < AppConfig.maxHintsPerDay; i++) RevealedHint(rank: 2 + i, word: 'w$i'),
      ];
      final db = AppPersistence.instance;
      await tester.runAsync(() => mode == 'pack'
          ? db.savePackState(PackPuzzleState(
              packId: 'bollywood',
              idx: 1,
              lang: 'en',
              guesses: const [],
              hintsUsed: hints.length,
              won: false,
              gaveUp: false,
              revealedHints: hints))
          : db.saveDayState(DayState(
              date: _date,
              lang: 'en',
              guesses: const [],
              hintsUsed: hints.length,
              won: false,
              gaveUp: false,
              revealedHints: hints)));
      await pump(
        tester,
        PuzzleScreen(
          lang: 'en',
          date: _date,
          isPractice: mode == 'practice',
          packId: mode == 'pack' ? 'bollywood' : null,
          packIdx: mode == 'pack' ? 1 : null,
          payloadClient: _Client(),
          onWin: () {},
          onLoss: () {},
        ),
      );
      final daily = mode == 'daily';
      expect(find.text(daily ? "TODAY'S CLUE" : 'CLUE'), findsOneWidget);
      expect(find.text(daily ? 'No more hints today' : 'No more hints'), findsOneWidget);
    });
  }

  testWidgets('a puzzle that cannot load says so without the error, and Retry loads it',
      (tester) async {
    await pump(
      tester,
      PuzzleScreen(
          lang: 'en',
          date: _date,
          payloadClient: _Client(failures: 1),
          onWin: () {},
          onLoss: () {}),
    );
    expect(find.text("Couldn't load the puzzle. Check your connection and try again."),
        findsOneWidget);
    expect(find.textContaining('secret-path'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await waitFor(tester, 'Your guess');
  });

  testWidgets('a pushed puzzle that cannot load has a way back; the daily tab has no bar',
      (tester) async {
    PuzzleScreen screen() => PuzzleScreen(
        lang: 'en',
        date: _date,
        isPractice: true,
        payloadClient: _Client(failures: 1),
        onWin: () {},
        onLoss: () {});
    await pump(tester, screen());
    expect(find.byType(AppBar), findsNothing);

    await pump(
      tester,
      Builder(
        key: UniqueKey(),
        builder: (context) => TextButton(
          onPressed: () =>
              Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen())),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await waitFor(tester, "Couldn't load the puzzle");
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('packs that cannot load say so without the error, and Retry loads them',
      (tester) async {
    await pump(tester, PackSelectorScreen(lang: 'en', catalog: _FailOnceCatalog()));
    expect(find.text("Couldn't load the packs. Check your connection and try again."),
        findsOneWidget);
    expect(find.textContaining('secret-path'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await waitFor(tester, 'Bollywood');
  });

  for (final won in [true, false]) {
    testWidgets('a pack ${won ? 'win' : 'loss'} reaches its result with the connection gone',
        (tester) async {
      await pump(tester,
          PackPuzzleListScreen(pack: _pack, lang: 'en', payloadClient: _Client(serves: 1)));
      await open(tester, 'Puzzle #1');
      won ? await win(tester) : await giveUp(tester);
      expect(find.text('OCEAN'), findsOneWidget);
    });
  }
}
