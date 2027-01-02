/// Older puzzles are named as what they are: one standing in for a missing day is a practice game
/// of its own day, never called today's or counted, a finished day reopened from the archive is not
/// called practice, and days kept out of the archive are never offered.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/archive/archive_screen.dart';
import 'package:mindmeld/main.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _today = '2026-12-31';
const _older = '2026-12-30';
const _olderNumber = 202;
const _sentence =
    "Today's puzzle isn't ready yet. This is the one from Dec\u00a030, for practice. "
    'Your streak is safe.';

/// "ocean" is the answer, "sea" is rank 2.
DailyPayload _payload(String date) {
  const salt = '7ca5996a071e2723';
  final json = jsonEncode({
    'v': 3,
    'lang': 'en',
    'date': date,
    'model': 'test',
    'n': 10000,
    'salt': salt,
    'words': {
      PayloadCodec.hashWord('ocean', salt): [1, 65535],
      PayloadCodec.hashWord('sea', salt): [2, 60000],
    },
    'hints': [
      [2, 'sea'],
    ],
    's': 'TbCpaqQ=',
    'clue': 'Salt water',
    'parGuesses': 3,
    'maxGuesses': 10,
  });
  return PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
}

/// Serves the puzzle of [served], or of the day asked for when null. The published list holds
/// [published] and cannot be read while it is null.
class _Client extends PayloadClient {
  _Client({this.served, this.published});
  String? served;
  Set<String>? published;
  final asked = <String>[];

  @override
  Future<PayloadResult> fetch(String lang, String date) async {
    asked.add(date);
    return PayloadResult(
      payload: _payload(served ?? date),
      source: PayloadSource.network,
      servedDate: served ?? date,
      requestedDate: date,
    );
  }

  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async => published;
}

class _NoAssets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw Exception('Asset not found: $key');
}

void main() {
  late Directory tmpDir;
  String? copied;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    // A player who uses Friends, so that any result meant for a group is kept on the device.
    SharedPreferences.setMockInitialValues({'social_display_name': 'Tester'});
    copied = null;
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_older_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> pump(WidgetTester tester, Widget app) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.pumpWidget(app);
    await pumpUntilLoaded(tester);
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) =>
      pumpUntil(tester, () => finder.evaluate().isNotEmpty, 'the expected widget');

  Future<void> tap(WidgetTester tester, Finder finder, Finder then) async {
    await tester.tap(finder);
    await tester.pump();
    await waitFor(tester, then);
    await pumpUntilLoaded(tester); // A hidden tab spins forever, so the app never settles.
  }

  Future<void> guess(WidgetTester tester, String word, Finder then) async {
    await tester.enterText(find.byType(TextField), word);
    await tap(tester, find.text('Guess'), then);
  }

  Future<String> share(WidgetTester tester) async {
    await tester.tap(find.text('Copy & Share'));
    await pumpUntil(tester, () => copied != null, 'the copied text');
    await tester.tap(find.text('Close'));
    await pumpUntilLoaded(tester);
    return copied!;
  }

  WarmerApp app(PayloadClient client, {DateTime Function()? now}) => WarmerApp(
        overrides: AppOverrides(
          payloadClient: client,
          skipOnboarding: true,
          fixedDate: now == null ? _today : null,
          now: now,
        ),
      );

  final winScreen = find.widgetWithText(AppBar, 'You got it!');
  final lossScreen = find.textContaining('Better luck next time');

  Future<DayState?> saved(WidgetTester tester, String date) =>
      tester.runAsync<DayState?>(() => AppPersistence.instance.loadDayState(date, 'en'));

  Future<void> save(WidgetTester tester, String date, String word, {required bool won}) =>
      tester.runAsync(() => AppPersistence.instance.saveDayState(DayState(
            date: date,
            lang: 'en',
            guesses: [
              Guess(
                word: word,
                rank: word == 'ocean' ? 1 : 2,
                similarity: 1,
                band: won ? TemperatureBand.win : TemperatureBand.hot,
              ),
            ],
            hintsUsed: 0,
            won: won,
            gaveUp: false,
          )));

  /// Streak and games played, the finished-game events, and the days waiting to go to Friends.
  Future<(int, int, Set<Object?>, List<String>)> counted(WidgetTester tester) async {
    return (await tester.runAsync(() async {
      final stats = await AppPersistence.instance.loadStats('en');
      final events = await AppPersistence.instance.exportAnalyticsBuffer();
      final waiting = await UnpostedResults.load();
      return (
        stats.currentStreak,
        stats.played,
        {for (final e in events) e['event_name']}.intersection(
            {'puzzle_started', 'win', 'loss', 'puzzle_completed', 'rival_outcome'}),
        [for (final r in waiting) r.date],
      );
    }))!;
  }

  /// The streak of two is as it was, and no event or group result came of the game.
  Future<void> expectNothingCounted(WidgetTester tester) async {
    final (streak, played, events, waiting) = await counted(tester);
    expect((streak, played), (2, 2));
    expect(events, isEmpty);
    expect(waiting, isEmpty);
    expect(await tester.runAsync(UnpostedResults.today), isNull);
  }

  /// A running streak of two, which a stand-in must neither extend, end nor show.
  Future<void> startStreak(WidgetTester tester) => tester.runAsync(() async {
        for (final day in [29, 30]) {
          await AppPersistence.instance
              .recordWin(lang: 'en', guessCount: 1, today: DateTime(2026, 12, day));
        }
      });

  final anyToday = find.textContaining(RegExp('today', caseSensitive: false));

  for (final end in ['win', 'give up', 'last guess']) {
    testWidgetsWithStorage('a stand-in puzzle ended by $end is saved under its own day and counted nowhere',
        (tester) async {
      await startStreak(tester);
      // One guess short of the budget, so that the next wrong one ends the game.
      if (end == 'last guess') {
        await tester.runAsync(() => AppPersistence.instance.saveDayState(const DayState(
            date: _older,
            lang: 'en',
            guesses: [],
            hintsUsed: 9,
            won: false,
            gaveUp: false)));
      }
      await pump(tester, app(_Client(served: _older)));
      await waitFor(tester, find.text('Salt water'));

      expect(find.text(_sentence), findsOneWidget);
      expect(find.textContaining('Dec 30, 2026'), findsOneWidget);
      expect(find.textContaining('Dec 31'), findsNothing);
      expect(find.text('CLUE'), findsOneWidget);
      expect(anyToday, findsOneWidget, reason: 'only the sentence that says it is not ready');

      if (end == 'win') {
        await guess(tester, 'ocean', winScreen);
      } else if (end == 'last guess') {
        await guess(tester, 'sea', lossScreen);
      } else {
        await guess(tester, 'sea', find.text('Give up'));
        await tester.tap(find.text('Give up'));
        await pumpUntilLoaded(tester);
        await tap(tester, find.widgetWithText(TextButton, 'Give up').last, lossScreen);
      }

      expect(find.text(_sentence), findsOneWidget);
      expect(find.textContaining('Puzzle #$_olderNumber'), findsOneWidget);
      expect(find.textContaining('#${_olderNumber + 1}'), findsNothing);
      final text = await share(tester);
      expect(text, startsWith('Warmer #$_olderNumber (English)'));
      expect(text, isNot(contains('streak')));
      expect(text.toLowerCase(), isNot(contains('today')));

      expect((await saved(tester, _older))!.isFinished, isTrue);
      expect(await saved(tester, _today), isNull);
      await expectNothingCounted(tester);
    });
  }

  testWidgetsWithStorage('when the real puzzle arrives later the same day its board is unsolved',
      (tester) async {
    final client = _Client(served: _older);
    await pump(tester, app(client));
    await waitFor(tester, find.text('Salt water'));
    await guess(tester, 'ocean', winScreen);

    client.served = null;
    await tester.pumpWidget(const SizedBox());
    await pump(tester, app(client));
    await waitFor(tester, find.text("TODAY'S CLUE"));

    expect(winScreen, findsNothing);
    expect(find.byKey(const Key('fallback-puzzle-label')), findsNothing);
    expect(find.text('Make your first guess above'), findsOneWidget);
  });

  for (final won in [true, false]) {
    testWidgetsWithStorage('after its day, the ${won ? 'win' : 'loss'} screen of a stand-in drops "today"',
        (tester) async {
      var now = DateTime(2026, 12, 31, 23, 59);
      await save(tester, _older, won ? 'ocean' : 'sea', won: won);
      if (!won) {
        await tester.runAsync(() => AppPersistence.instance.saveDayState(const DayState(
            date: _older, lang: 'en', guesses: [], hintsUsed: 0, won: false, gaveUp: true)));
      }
      await pump(tester, app(_Client(served: _older), now: () => now));
      await waitFor(tester, won ? winScreen : lossScreen);
      expect(find.text(_sentence), findsOneWidget);

      now = DateTime(2027, 1, 1, 0, 1);
      await tester.pump(const Duration(seconds: 31));
      await waitFor(tester, find.text('This is the one from Dec\u00a030, for practice.'));
      expect(won ? winScreen : lossScreen, findsOneWidget);
      expect(find.textContaining("isn't ready"), findsNothing);
      expect(find.textContaining('streak is safe'), findsNothing);
    });
  }

  testWidgetsWithStorage('a stand-in already finished shows its result, once', (tester) async {
    await startStreak(tester);
    await save(tester, _older, 'ocean', won: true);
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, winScreen);
    await pumpUntilLoaded(tester);

    expect(find.text(_sentence), findsOneWidget);
    expect(find.textContaining('Puzzle #$_olderNumber'), findsOneWidget);
    expect(await share(tester), isNot(contains('streak')));

    await tap(tester, find.widgetWithText(TextButton, 'Back'), find.text('View result'));
    expect(winScreen, findsNothing, reason: 'Back must not bounce to the result again');
    expect(find.text(_sentence), findsOneWidget);
    await expectNothingCounted(tester);
  });

  testWidgetsWithStorage('a stand-in half played carries on', (tester) async {
    await save(tester, _older, 'sea', won: false);
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, find.textContaining('Latest: sea'));

    await guess(tester, 'ocean', winScreen);
    expect((await saved(tester, _older))!.guesses.map((g) => g.word), ['sea', 'ocean']);
    expect(await saved(tester, _today), isNull);
  });

  testWidgetsWithStorage('switching language and back keeps the stand-in apart from today', (tester) async {
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, find.text('Salt water'));
    await guess(tester, 'ocean', winScreen);

    Future<void> choose(String edition) async {
      await tap(tester, find.text('Settings'), find.textContaining(edition));
      await tester.tap(find.textContaining(edition).first);
      await pumpUntilLoaded(tester);
      await tester.tap(find.text('Puzzle'));
      await pumpUntilLoaded(tester);
    }

    await choose('Hinglish');
    await waitFor(tester, find.text('Salt water'));
    expect(winScreen, findsNothing);
    expect(find.text(_sentence), findsOneWidget);

    await choose('English');
    await waitFor(tester, winScreen);
    await pumpUntilLoaded(tester);
    expect(find.text(_sentence), findsOneWidget);
    expect(await saved(tester, _today), isNull);
    expect((await counted(tester)).$4, isEmpty);
  });

  // Before this change a stand-in game was saved under today.
  testWidgetsWithStorage("a game saved under today is not shown as the stand-in's result", (tester) async {
    await save(tester, _today, 'ocean', won: true);
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, find.text('Salt water'));
    await pumpUntilLoaded(tester);

    expect(winScreen, findsNothing);
    expect(find.text(_sentence), findsOneWidget);
    expect(find.text('Make your first guess above'), findsOneWidget);
  });

  testWidgetsWithStorage('a stand-in being played is kept through a short break at midnight', (tester) async {
    var now = DateTime(2026, 12, 31, 23, 58);
    final client = _Client(served: _older);
    await pump(tester, app(client, now: () => now));
    await waitFor(tester, find.text('Salt water'));
    await guess(tester, 'sea', find.text('Give up'));

    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    now = now.add(const Duration(minutes: 5));
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await pumpUntilLoaded(tester);

    expect(client.asked, isNot(contains('2027-01-01')));
    expect(find.textContaining('Latest: sea'), findsOneWidget);
  });

  testWidgetsWithStorage('a replay whose file is missing says it could not load', (tester) async {
    await pump(
      tester,
      MaterialApp(
        home: ArchiveScreen(
          lang: 'en',
          today: DateTime.parse(_today),
          payloadClient: _Client(served: '2026-12-28', published: {_older}),
        ),
      ),
    );
    await tap(tester, find.text('Puzzle #$_olderNumber'), find.text('Retry'));

    expect(find.text("Couldn't load the puzzle. Check your connection and try again."),
        findsOneWidget);
    expect(find.text('Salt water'), findsNothing);
    expect(await saved(tester, _older), isNull);
  });

  testWidgetsWithStorage('a stand-in puzzle with every hint shown does not speak of today', (tester) async {
    await tester.runAsync(() => AppPersistence.instance.saveDayState(DayState(
          date: _older,
          lang: 'en',
          guesses: const [],
          hintsUsed: AppConfig.maxHintsPerDay,
          won: false,
          gaveUp: false,
          revealedHints: [
            for (var i = 0; i < AppConfig.maxHintsPerDay; i++)
              RevealedHint(rank: 2 + i, word: 'w$i'),
          ],
        )));
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, find.text('No more hints'));
    expect(anyToday, findsOneWidget);
  });

  testWidgetsWithStorage("today's own puzzle is worded as before", (tester) async {
    await pump(tester, app(_Client()));
    await waitFor(tester, find.text('Salt water'));

    expect(find.textContaining('Dec 31, 2026'), findsOneWidget);
    expect(find.text("TODAY'S CLUE"), findsOneWidget);
    expect(find.byKey(const Key('fallback-puzzle-label')), findsNothing);
    await guess(tester, 'ocean', winScreen);
    expect(find.textContaining('Puzzle #${_olderNumber + 1}'), findsOneWidget);
    expect((await saved(tester, _today))!.won, isTrue);
    final (streak, played, events, waiting) = await counted(tester);
    expect((streak, played), (1, 1));
    expect(waiting, [_today]);
    expect(events, containsAll({'puzzle_started', 'win', 'puzzle_completed'}));
  });

  testWidgetsWithStorage('a daily finished on its day is not called practice when reopened', (tester) async {
    await tester.runAsync(() => AppPersistence.instance.saveDayState(const DayState(
          date: _older,
          lang: 'en',
          guesses: [
            Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win),
          ],
          hintsUsed: 0,
          won: true,
          gaveUp: false,
        )));
    await pump(
      tester,
      MaterialApp(
        home: ArchiveScreen(
          lang: 'en',
          today: DateTime.parse(_today),
          payloadClient: _Client(published: {_older}),
        ),
      ),
    );
    await tap(tester, find.text('Puzzle #$_olderNumber'), find.text('View result'));
    await tap(tester, find.text('View result'), find.text('OCEAN'));

    expect(find.textContaining('Puzzle #$_olderNumber'), findsOneWidget);
    expect(find.textContaining('Practice'), findsNothing);
    expect(await share(tester), startsWith('Warmer #$_olderNumber (English)'));
  });

  testWidgetsWithStorage('a past day played from the archive is called practice', (tester) async {
    await pump(
      tester,
      MaterialApp(
        home: ArchiveScreen(
          lang: 'en',
          today: DateTime.parse(_today),
          payloadClient: _Client(published: {_older}),
        ),
      ),
    );
    await tap(tester, find.text('Puzzle #$_olderNumber'), find.text('Guess'));
    await guess(tester, 'ocean', find.widgetWithText(AppBar, 'You got it!'));

    expect(find.textContaining('Practice Puzzle #$_olderNumber'), findsOneWidget);
    expect(await share(tester), startsWith('Warmer · Practice #$_olderNumber (English)'));
  });

  testWidgetsWithStorage('a list that cannot be read shows no days; Retry shows them', (tester) async {
    final client = _Client();
    await pump(
      tester,
      MaterialApp(
        home: ArchiveScreen(lang: 'en', today: DateTime.parse(_today), payloadClient: client),
      ),
    );
    expect(find.text("Couldn't load past puzzles. Check your connection and try again."),
        findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
    expect(find.textContaining('Puzzle #'), findsNothing);

    client.published = {_older};
    await tap(tester, find.text('Retry'), find.text('Puzzle #$_olderNumber'));
    expect(find.byType(ListTile), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  Future<void> openTab(WidgetTester tester, String name) async {
    await tester.tap(find.widgetWithText(NavigationDestination, name));
    await pumpUntilLoaded(tester);
  }

  final row = find.text('Puzzle #$_olderNumber');
  final back = find.widgetWithText(TextButton, 'Back');

  // The board stays mounted behind the Practice tab, which can play the same older day.
  testWidgetsWithStorage('the stand-in board does not overwrite the day as played from Practice',
      (tester) async {
    await pump(tester, app(_Client(served: _older, published: {_older})));
    await waitFor(tester, find.text('Salt water'));

    await openTab(tester, 'Practice');
    await tap(tester, row, find.text('Guess'));
    await guess(tester, 'ocean', winScreen);
    await tap(tester, back, row);
    // The closing route takes taps until it has gone.
    await tester.pump(const Duration(seconds: 1));
    await openTab(tester, 'Puzzle');
    expect(find.text(_sentence), findsOneWidget, reason: 'the board is showing');
    // A stale board still takes guesses.
    if (find.byType(TextField).evaluate().isNotEmpty) {
      await tester.enterText(find.byType(TextField), 'sea');
      await tester.tap(find.text('Guess'));
      await pumpUntilLoaded(tester);
    }

    final day = (await saved(tester, _older))!;
    expect(day.won, isTrue);
    expect(day.guesses.map((g) => g.word), ['ocean']);
    expect(find.text('View result'), findsOneWidget);
  });

  testWidgetsWithStorage('a stand-in finished after the list was loaded is not then called practice',
      (tester) async {
    await pump(tester, app(_Client(served: _older, published: {_older})));
    await waitFor(tester, find.text('Salt water'));
    await openTab(tester, 'Practice');
    expect(row, findsOneWidget);

    await openTab(tester, 'Puzzle');
    await guess(tester, 'ocean', winScreen);
    await openTab(tester, 'Practice');
    await tap(tester, row, find.text('View result'));
    await tap(tester, find.text('View result'), back);

    expect(find.textContaining('Puzzle #$_olderNumber'), findsWidgets);
    expect(find.textContaining('Practice Puzzle'), findsNothing);
  });

  testWidgetsWithStorage('a half-played day finished from the archive is called practice', (tester) async {
    await save(tester, _older, 'sea', won: false);
    await pump(
      tester,
      MaterialApp(
        home: ArchiveScreen(
          lang: 'en',
          today: DateTime.parse(_today),
          payloadClient: _Client(published: {_older}),
        ),
      ),
    );
    await tap(tester, row, find.text('Guess'));
    await guess(tester, 'ocean', winScreen);

    expect(find.textContaining('Practice Puzzle #$_olderNumber'), findsOneWidget);
  });

  // The day may have ended a streak when it was the daily game; the stand-in result says nothing.
  testWidgetsWithStorage('a lost day standing in does not speak of the streak it ended', (tester) async {
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('streak_ended_en', _older);
      await AppPersistence.instance.saveDayState(const DayState(
          date: _older, lang: 'en', guesses: [], hintsUsed: 0, won: false, gaveUp: true));
    });
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, lossScreen);
    await pumpUntilLoaded(tester);

    expect(await share(tester), isNot(contains('streak')));
  });

  testWidgetsWithStorage('a hint on a stand-in is reported for its own day', (tester) async {
    await pump(tester, app(_Client(served: _older)));
    await waitFor(tester, find.text('Salt water'));
    await tap(tester, find.textContaining('Hint ('), find.text('Hints revealed'));

    final events = await tester.runAsync(AppPersistence.instance.exportAnalyticsBuffer);
    final hint = events!.singleWhere((e) => e['event_name'] == 'hint_used');
    expect((jsonDecode(hint['props_json'] as String) as Map)['day'], _older);
  });

  testWidgetsWithStorage('a new day forgets which days stood in', (tester) async {
    var now = DateTime(2026, 12, 31, 12);
    final client = _Client(served: _older);
    await pump(tester, app(client, now: () => now));
    await waitFor(tester, find.text('Salt water'));
    await guess(tester, 'sea', find.text('Give up'));
    // The English stand-in is half played, and its board is not loaded again.
    await openTab(tester, 'Settings');
    await tester.tap(find.textContaining('Hinglish').first);
    await pumpUntilLoaded(tester);
    await openTab(tester, 'Puzzle');

    Future<void> leave(Duration away) async {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      now = now.add(away);
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await pumpUntilLoaded(tester);
    }

    await leave(const Duration(days: 1));
    expect(client.asked, contains('2027-01-01'));
    now = DateTime(2027, 1, 1, 23, 58);
    await leave(const Duration(minutes: 5));

    expect(client.asked, contains('2027-01-02'), reason: 'nothing of today is being played');
  });

  group('the stand-in puzzle', () {
    final bytes = File('assets/payloads/en/2026-06-12.json.gz').readAsBytesSync();

    PayloadClient client(Map<String, bool> days, List<String> asked, {bool manifest = true}) =>
        PayloadClient(
          baseUrl: 'https://example.com/payloads',
          assetBundle: _NoAssets(),
          httpClient: MockClient((request) async {
            final file = request.url.pathSegments.last;
            if (file == 'manifest.json') {
              if (!manifest) return http.Response('Not Found', 404);
              return http.Response(
                jsonEncode({
                  'langs': {
                    'en': {
                      'days': [
                        for (final d in days.entries) {'date': d.key, 'archive': d.value},
                      ],
                    },
                  },
                }),
                200,
              );
            }
            final date = file.replaceAll('.json.gz', '');
            asked.add(date);
            return days.containsKey(date)
                ? http.Response.bytes(bytes, 200)
                : http.Response('Not Found', 404);
          }),
        );

    test('is never a day kept out of the archive', () async {
      final asked = <String>[];
      final result = await client(
        {'2026-12-28': true, '2026-12-29': false, '2026-12-30': false},
        asked,
      ).fetch('en', _today);
      expect(result.servedDate, '2026-12-28');
      expect(asked, [_today, '2026-12-28']);
    });

    test('is not picked when the list of kept-out days cannot be read', () async {
      final asked = <String>[];
      await expectLater(
        client({_older: true}, asked, manifest: false).fetch('en', _today),
        throwsException,
      );
      expect(asked, [_today]);
    });
  });
}
