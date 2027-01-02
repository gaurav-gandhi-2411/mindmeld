/// The date changing while the app is open. The board, its result, the streak and the group result
/// must all stay with the day the player opened. A new day starts when they come back, or when they
/// ask for it from the bar shown at midnight.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/onboarding/first_run.dart';
import 'package:mindmeld/main.dart';
import 'package:mindmeld/features/puzzle/day_ready_bar.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

// In the past, so that code reading the real clock instead of the day played breaks the streak.
const _first = '2026-06-13';
const _second = '2026-06-14';
const _older = '2026-06-12';
const _ready = "Today's puzzle is ready.";
const _finishThis = '$_ready Finish this one first: it still counts for Jun\u00a013.';

/// The answer is "ocean" on the first day and "river" on the second.
class _Client extends PayloadClient {
  _Client(this.maxGuesses, {this.missing});
  final int maxGuesses;

  /// A day with no puzzle: the day before [_first] stands in for it.
  final String? missing;

  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async => {
    _first,
    _second,
  };

  @override
  Future<PayloadResult> fetchOnboarding(String lang) => fetch(lang, _older);

  @override
  Future<PayloadResult> fetch(String lang, String requested) async {
    final date = requested == missing ? _older : requested;
    const salt = '7ca5996a071e2723';
    final answer = date == _second ? 'river' : 'ocean';
    // The hidden answer is stored XORed with a key that depends on the salt only.
    final ocean = base64Decode('TbCpaqQ=');
    final hidden = [
      for (var i = 0; i < 5; i++) ocean[i] ^ 'ocean'.codeUnitAt(i) ^ answer.codeUnitAt(i),
    ];
    final json = jsonEncode({
      'v': 3,
      'lang': lang,
      'date': date,
      'model': 'test',
      'n': 10000,
      'salt': salt,
      'words': {
        PayloadCodec.hashWord(answer, salt): [1, 65535],
        PayloadCodec.hashWord('sea', salt): [2, 60000],
      },
      'hints': [
        [2, 'sea'],
      ],
      's': base64Encode(hidden),
      'clue': 'Clue of $date',
      'maxGuesses': maxGuesses,
      'parGuesses': 4,
    });
    return PayloadResult(
      payload: PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json)))),
      source: PayloadSource.network,
      servedDate: date,
      requestedDate: requested,
    );
  }
}

void main() {
  late Directory tmpDir;
  late DateTime now;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    now = DateTime(2026, 6, 13, 23, 58);
    SharedPreferences.setMockInitialValues({});
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_midnight_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> waitFor(WidgetTester tester, Finder finder, String what) =>
      pumpUntil(tester, () => finder.evaluate().isNotEmpty, what);

  Future<void> open(
    WidgetTester tester, {
    int maxGuesses = 10,
    String? missing,
    String shows = _first,
    bool tutorial = false,
  }) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WarmerApp(
        overrides: AppOverrides(
          payloadClient: _Client(maxGuesses, missing: missing),
          skipOnboarding: !tutorial,
          now: () => now,
        ),
      ),
    );
    await waitFor(tester, find.text(tutorial ? 'Learn to play' : 'Clue of $shows'), 'the day');
  }

  Future<void> guess(WidgetTester tester, String word) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Guess'));
    await tester.pump();
  }

  /// Leaves the app for [away] and comes back.
  Future<void> leave(WidgetTester tester, Duration away) async {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    now = now.add(away);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await pumpUntilLoaded(tester);
  }

  Future<DayState?> saved(WidgetTester tester, String date) =>
      tester.runAsync<DayState?>(() => AppPersistence.instance.loadDayState(date, 'en'));

  /// Lets the app decide whether to keep the going game, so that "nothing changed" is tested after
  /// the decision, which reads the saved game of each language.
  Future<void> decided(WidgetTester tester) => pumpUntilLoaded(tester);

  final winScreen = find.widgetWithText(AppBar, 'You got it!');
  final lossScreen = find.textContaining('Better luck next time');

  testWidgetsWithStorage('a game won after midnight shows its win, for the day it was opened', (tester) async {
    await open(tester);
    await guess(tester, 'sea');
    await waitFor(tester, find.text('Give up'), 'the first guess');
    now = DateTime(2026, 6, 14, 0, 3);
    // Changing tab rebuilds the app, which must not change the day under the board.
    await tester.tap(find.text('Stats'));
    await tester.pump();
    await tester.tap(find.text('Puzzle'));
    await tester.pump();
    await guess(tester, 'ocean');
    await waitFor(tester, winScreen, 'the win screen');
    await pumpUntilLoaded(tester);

    expect(find.text('OCEAN'), findsOneWidget);
    expect((await saved(tester, _first))!.won, isTrue);
    expect(await saved(tester, _second), isNull);

    // Coming back to the app starts the new day, with the streak carried on.
    await leave(tester, const Duration(minutes: 1));
    await waitFor(tester, find.text('Clue of $_second'), 'the second day');
    expect(winScreen, findsNothing);
    await guess(tester, 'river');
    await waitFor(tester, winScreen, 'the second win');
    await pumpUntilLoaded(tester);
    expect(find.text('RIVER'), findsOneWidget);
    final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
    expect((stats!.played, stats.currentStreak), (2, 2));
  });

  testWidgetsWithStorage('a game given up after midnight shows its loss', (tester) async {
    await open(tester);
    await guess(tester, 'sea');
    await waitFor(tester, find.text('Give up'), 'the first guess');
    now = DateTime(2026, 6, 14, 0, 3);
    await tester.tap(find.text('Give up'));
    // Not pumpAndSettle: without Firebase the hidden Friends tab spins forever.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
    await tester.pump();
    await waitFor(tester, lossScreen, 'the loss screen');
    await pumpUntilLoaded(tester);
    expect(find.text('OCEAN'), findsOneWidget);
    expect((await saved(tester, _first))!.gaveUp, isTrue);
  });

  testWidgetsWithStorage('coming back on a new day starts it when no game was going', (tester) async {
    await open(tester);
    await leave(tester, const Duration(minutes: 5));
    await waitFor(tester, find.text('Clue of $_second'), 'the second day');
  });

  testWidgetsWithStorage('a short break past midnight keeps a game that is going; a long one ends it', (
    tester,
  ) async {
    await open(tester);
    await guess(tester, 'sea');
    await waitFor(tester, find.text('Give up'), 'the first guess');
    await leave(tester, const Duration(minutes: 5));
    await decided(tester);
    expect(find.text('Clue of $_first'), findsOneWidget);
    expect(find.text('Give up'), findsOneWidget);

    await leave(tester, const Duration(hours: 8));
    await waitFor(tester, find.text('Clue of $_second'), 'the second day');
    expect(find.text('Give up'), findsNothing);
    expect((await saved(tester, _first))!.guesses, hasLength(1));
  });

  testWidgetsWithStorage('Stats opened after midnight does not break the streak of the game going on', (
    tester,
  ) async {
    await tester.runAsync(
      () => AppPersistence.instance.recordWin(
        lang: 'en',
        guessCount: 3,
        today: DateTime(2026, 6, 12),
      ),
    );
    await open(tester);
    await guess(tester, 'sea');
    await waitFor(tester, find.text('Give up'), 'the first guess');
    now = DateTime(2026, 6, 14, 0, 3);
    await tester.tap(find.text('Stats'));
    await pumpUntilLoaded(tester);
    await tester.tap(find.text('Puzzle'));
    await tester.pump();
    await guess(tester, 'ocean');
    await waitFor(tester, winScreen, 'the win screen');
    await pumpUntilLoaded(tester);
    final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
    expect(stats!.currentStreak, 2);
  });

  testWidgetsWithStorage('Practice lists the finished day once the new one has started', (tester) async {
    await open(tester);
    await tester.tap(find.text('Practice'));
    await pumpUntilLoaded(tester);
    expect(find.textContaining(', Jun 13'), findsNothing);
    await leave(tester, const Duration(hours: 8));
    await waitFor(tester, find.textContaining(', Jun 13'), 'the first day under Practice');
  });

  testWidgetsWithStorage('changing language after midnight shows that day\'s result', (tester) async {
    await tester.runAsync(
      () => AppPersistence.instance.saveDayState(
        DayState(
          date: _first,
          lang: 'hi-en',
          guesses: [Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win)],
          hintsUsed: 0,
          won: true,
          gaveUp: false,
        ),
      ),
    );
    await open(tester);
    now = DateTime(2026, 6, 14, 0, 3);
    await tester.tap(find.text('Settings'));
    await pumpUntilLoaded(tester);
    await tester.tap(find.textContaining('Hinglish').first);
    await pumpUntilLoaded(tester);
    await tester.tap(find.text('Puzzle'));
    await waitFor(tester, winScreen, 'the Hinglish result');
    expect(find.text('OCEAN'), findsOneWidget);
  });

  for (final (what, word) in [('win', 'ocean'), ('loss', 'sea')]) {
    testWidgetsWithStorage('a $what reported after the new day has started is ignored', (tester) async {
      await open(tester, maxGuesses: 1);
      await guess(tester, word);
      // The board shows the end for a moment before it reports it; leave and return in between.
      for (var i = 0; i < 200 && find.text('View result').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(find.text('View result'), findsOneWidget);
      expect(winScreen, findsNothing);
      expect(lossScreen, findsNothing);
      await leave(tester, const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 1));
      await pumpUntilLoaded(tester);
      expect(winScreen, findsNothing);
      expect(lossScreen, findsNothing);
      expect(find.text('Clue of $_second'), findsOneWidget);
    });
  }

  testWidgetsWithStorage('a missed day ends the streak on an open Stats screen', (tester) async {
    await open(tester);
    await guess(tester, 'ocean');
    await waitFor(tester, winScreen, 'the win screen');
    await tester.tap(find.text('Stats'));
    await pumpUntilLoaded(tester);
    Future<int> streak() async =>
        (await tester.runAsync(() => AppPersistence.instance.loadStats('en')))!.currentStreak;
    expect(await streak(), 1);
    await leave(tester, const Duration(days: 2));
    // Stats refreshes without a spinner, so there is nothing on screen to wait for.
    for (var i = 0; i < 100 && await streak() != 0; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(await streak(), 0);
  });

  testWidgetsWithStorage('a short break keeps a game going in the other language', (tester) async {
    await tester.runAsync(
      () => AppPersistence.instance.saveDayState(
        DayState(
          date: _first,
          lang: 'hi-en',
          guesses: [Guess(word: 'sea', rank: 2, similarity: 0.8, band: TemperatureBand.hot)],
          hintsUsed: 0,
          won: false,
          gaveUp: false,
        ),
      ),
    );
    await open(tester);
    await leave(tester, const Duration(minutes: 5));
    await decided(tester);
    expect(find.text('Clue of $_first'), findsOneWidget);
  });

  testWidgetsWithStorage('Friends shows the day being played', (tester) async {
    String friendsDay() =>
        tester.widget<SocialHomeScreen>(find.byType(SocialHomeScreen, skipOffstage: false)).date;
    await open(tester);
    await guess(tester, 'sea');
    await waitFor(tester, find.text('Give up'), 'the first guess');
    now = DateTime(2026, 6, 14, 0, 3);
    await tester.tap(find.text('Stats'));
    await tester.pump();
    expect(friendsDay(), _first);
    await leave(tester, const Duration(hours: 8));
    expect(friendsDay(), _second);
    await decided(tester);
  });

  testWidgetsWithStorage('coming back on the same day changes nothing', (tester) async {
    now = DateTime(2026, 6, 13, 9);
    await open(tester);
    await guess(tester, 'ocean');
    await waitFor(tester, winScreen, 'the win screen');
    await leave(tester, const Duration(hours: 8));
    expect(winScreen, findsOneWidget);

    // A result that was closed stays closed: nothing is started again.
    await pumpUntilLoaded(tester);
    await tester.ensureVisible(find.widgetWithText(TextButton, 'Back'));
    await tester.tap(find.widgetWithText(TextButton, 'Back'));
    await waitFor(tester, find.text('View result'), 'the board');
    await leave(tester, const Duration(hours: 2)); // still June 13
    await decided(tester);
    expect(winScreen, findsNothing);
  });

  for (final (how, press) in [('guesses', 'Guess'), ('hints', 'Hint (')]) {
    testWidgetsWithStorage('a streak lost when the $how run out is noted for the day played', (tester) async {
      await tester.runAsync(
        () => AppPersistence.instance.recordWin(
          lang: 'en',
          guessCount: 3,
          today: DateTime(2026, 6, 12),
        ),
      );
      await open(tester, maxGuesses: 1);
      if (press == 'Guess') {
        await guess(tester, 'sea');
      } else {
        await tester.tap(find.textContaining(press));
        await tester.pump();
      }
      await waitFor(tester, lossScreen, 'the loss screen');
      await pumpUntilLoaded(tester);
      final ended =
          await tester.runAsync(() => AppPersistence.instance.streakEndedOn('en', _first));
      expect(ended, isTrue);
    });
  }

  group('the bar at midnight', () {
    final bar = find.byType(DayReadyBar);
    final play = find.widgetWithText(FilledButton, 'Play');

    /// Midnight passes with the app in front. A minute later the bar has to be there.
    Future<void> midnight(WidgetTester tester) async {
      now = DateTime(2026, 6, 14, 0, 0, 5);
      await tester.pump(const Duration(minutes: 1));
      await decided(tester);
    }

    Future<void> saveGoing(WidgetTester tester, String lang) async {
      await tester.runAsync(
        () => AppPersistence.instance.saveDayState(
          DayState(
            date: _first,
            lang: lang,
            guesses: [Guess(word: 'sea', rank: 2, similarity: 0.8, band: TemperatureBand.hot)],
            hintsUsed: 0,
            won: false,
            gaveUp: false,
          ),
        ),
      );
    }

    Future<void> choose(WidgetTester tester, String language) async {
      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await pumpUntilLoaded(tester);
      await tester.tap(find.textContaining(language).first);
      await decided(tester);
    }

    testWidgetsWithStorage('is not there before midnight', (tester) async {
      await open(tester);
      now = DateTime(2026, 6, 13, 23, 59, 59);
      await tester.pump(const Duration(minutes: 2));
      await decided(tester);
      expect(bar, findsNothing);
    });

    testWidgetsWithStorage('offers Play on every tab and changes nothing until it is tapped', (tester) async {
      await open(tester);
      await midnight(tester);
      expect(find.text(_ready), findsOneWidget);
      expect(find.text('Clue of $_first'), findsOneWidget);
      for (final tab in ['Practice', 'Stats', 'Settings', 'Friends']) {
        await tester.tap(find.text(tab));
        await tester.pump();
        expect(play, findsOneWidget, reason: tab);
      }
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 0);
      expect(bar, findsNothing);
      await decided(tester);
    });

    testWidgetsWithStorage('has no button while a game is going; the game counts for its own day', (
      tester,
    ) async {
      await open(tester);
      await guess(tester, 'sea');
      await waitFor(tester, find.text('Give up'), 'the first guess');
      await midnight(tester);
      expect(find.text(_finishThis), findsOneWidget);
      expect(find.text('Play'), findsNothing);
      expect(find.text('Clue of $_first'), findsOneWidget);

      now = DateTime(2026, 6, 14, 0, 10);
      await guess(tester, 'ocean');
      await waitFor(tester, find.text(_ready), 'the bar after the win');
      await waitFor(tester, winScreen, 'the win screen');
      await pumpUntilLoaded(tester);
      expect((await saved(tester, _first))!.won, isTrue);

      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      expect(winScreen, findsNothing);
      await guess(tester, 'river');
      await waitFor(tester, winScreen, 'the second win');
      await pumpUntilLoaded(tester);
      final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
      expect((stats!.played, stats.currentStreak), (2, 2));
    });

    testWidgetsWithStorage('loses its button at a first guess and gets it back on giving up', (tester) async {
      await open(tester);
      await midnight(tester);
      expect(play, findsOneWidget);
      await guess(tester, 'sea');
      await waitFor(tester, find.text(_finishThis), 'the bar after a guess');
      expect(play, findsNothing);
      await tester.tap(find.text('Give up'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
      await tester.pump();
      await waitFor(tester, find.text(_ready), 'the bar after giving up');
      expect(play, findsOneWidget);
      await waitFor(tester, lossScreen, 'the loss screen');
      await pumpUntilLoaded(tester);
    });

    testWidgetsWithStorage('counts a hint as a game going', (tester) async {
      await open(tester);
      await tester.tap(find.textContaining('Hint ('));
      await decided(tester);
      await midnight(tester);
      expect(find.text(_finishThis), findsOneWidget);
    });

    for (final (lang, name, otherName, other) in [
      ('en', 'Hinglish', 'English', 'hi-en'),
      ('hi-en', 'English', 'Hinglish', 'en'),
    ]) {
      testWidgetsWithStorage('names a $name game going in the other language', (tester) async {
        SharedPreferences.setMockInitialValues({'selected_lang': lang});
        await saveGoing(tester, other);
        await open(tester);
        await midnight(tester);
        final warning = '$_ready Finish your Jun\u00a013 $name game before you tap Play, '
            "or it won't count.";
        expect(find.text(warning), findsOneWidget);
        expect(play, findsOneWidget);

        // Switched to it, it is the game on the board; switched back, the other one again.
        await choose(tester, name);
        expect(find.text(_finishThis), findsOneWidget);
        await choose(tester, otherName);
        expect(find.text(warning), findsOneWidget);

        // Play moves both languages to today and leaves that game as it was.
        await tester.tap(play);
        await waitFor(tester, find.text('Clue of $_second'), 'the second day');
        expect(bar, findsNothing);
        await choose(tester, name);
        await tester.tap(find.text('Puzzle'));
        await waitFor(tester, find.text('Clue of $_second'), 'the second day in $name');
        await decided(tester);
        final left =
            await tester.runAsync(() => AppPersistence.instance.loadDayState(_first, other));
        expect((left!.isFinished, left.guesses.length), (false, 1));
      });
    }

    testWidgetsWithStorage('offers Play over a stand-in that is going', (tester) async {
      await open(tester, missing: _first, shows: _older);
      await guess(tester, 'sea');
      await waitFor(tester, find.text('Give up'), 'the first guess');
      final note = find.textContaining("isn't ready yet");
      expect(note, findsOneWidget);
      await midnight(tester);
      expect(find.text(_ready), findsOneWidget);
      expect(play, findsOneWidget);
      // The stand-in is still named, without saying that today's puzzle is missing.
      expect(note, findsNothing);
      expect(find.text('This is the one from Jun\u00a012, for practice.'), findsOneWidget);
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      await decided(tester);
    });

    testWidgetsWithStorage('is there at once after a short break that kept the game', (tester) async {
      await open(tester);
      await guess(tester, 'sea');
      await waitFor(tester, find.text('Give up'), 'the first guess');
      await leave(tester, const Duration(minutes: 5));
      await decided(tester);
      expect(find.text(_finishThis), findsOneWidget);
      expect(find.text('Clue of $_first'), findsOneWidget);
    });

    testWidgetsWithStorage('is not there, or goes, when the clock is set back', (tester) async {
      await open(tester);
      now = DateTime(2026, 6, 12, 12);
      await tester.pump(const Duration(minutes: 1));
      await decided(tester);
      expect(bar, findsNothing);

      await midnight(tester);
      expect(bar, findsOneWidget);
      now = DateTime(2026, 6, 12, 12);
      await tester.pump(const Duration(minutes: 1));
      await decided(tester);
      expect(bar, findsNothing);
    });

    testWidgetsWithStorage('heads the clue "today\'s" only while its day is today', (tester) async {
      await open(tester);
      expect(find.text("TODAY'S CLUE"), findsOneWidget);
      await midnight(tester);
      expect(find.text('CLUE'), findsOneWidget);
      expect(find.text("TODAY'S CLUE"), findsNothing);
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      expect(find.text("TODAY'S CLUE"), findsOneWidget);
      await decided(tester);
    });

    testWidgetsWithStorage('How to play says what happens to a game played past midnight', (tester) async {
      await open(tester);
      await tester.tap(find.text('Settings'));
      await pumpUntilLoaded(tester);
      await tester.tap(find.text('How to play'));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('Next'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
      const sentence = 'Playing past midnight? Finish before you leave, and it still counts for '
          "that puzzle's day.";
      expect(find.textContaining(sentence), findsOneWidget);
    });

    testWidgetsWithStorage('comes when only the year, not the day of the month, goes up', (tester) async {
      now = DateTime(2025, 12, 31, 23, 58);
      await open(tester, shows: '2025-12-31');
      now = DateTime(2026, 1, 1, 0, 0, 5);
      await tester.pump(const Duration(minutes: 1));
      await decided(tester);
      expect(play, findsOneWidget);
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of 2026-01-01'), 'New Year');
      await decided(tester);
    });

    testWidgetsWithStorage('is not left over from a midnight during the tutorial', (tester) async {
      SharedPreferences.setMockInitialValues({kOnboardingStateKey: 'started'});
      await open(tester, tutorial: true);
      await midnight(tester);
      expect(bar, findsNothing);
      await tester.tap(find.text("Skip to today's puzzle"));
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      expect(bar, findsNothing);
      await decided(tester);
    });

    testWidgetsWithStorage('survives a double tap on Play', (tester) async {
      await open(tester);
      await midnight(tester);
      await tester.tap(play);
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      await decided(tester);
      expect(find.text('Clue of $_second'), findsOneWidget);
      expect(bar, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgetsWithStorage('Play tapped before the win screen comes keeps the win', (tester) async {
      SharedPreferences.setMockInitialValues({'social_display_name': 'Asha'});
      await open(tester);
      await guess(tester, 'sea');
      await waitFor(tester, find.text('Give up'), 'the first guess');
      await midnight(tester);
      await guess(tester, 'ocean');
      // The board shows the win for a moment before the result screen; tap in between.
      for (var i = 0; i < 200 && play.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(winScreen, findsNothing);
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      await tester.pump(const Duration(seconds: 1));
      await decided(tester);
      expect(winScreen, findsNothing);
      final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
      expect((stats!.wins, stats.currentStreak), (1, 1));
      // Kept for the player's groups, which the result screen never got to post to.
      final kept = await tester.runAsync(UnpostedResults.load);
      expect(kept!.map((r) => r.date), [_first]);
      // Under the puzzle's day, so a group joined on the new day does not get it as today's.
      expect((await tester.runAsync(UnpostedResults.today))?.date, _first);
    });

    testWidgetsWithStorage('is there after a pushed page is closed, if midnight passed meanwhile', (
      tester,
    ) async {
      await open(tester);
      unawaited(
        Navigator.of(tester.element(find.byType(NavigationBar))).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(appBar: AppBar(title: const Text('A page on top'))),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await midnight(tester);
      expect(bar, findsNothing);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(play, findsOneWidget);
      await tester.tap(play);
      await waitFor(tester, find.text('Clue of $_second'), 'the second day');
      await decided(tester);
    });

    testWidgetsWithStorage('is not shown over How to play', (tester) async {
      await open(tester);
      await midnight(tester);
      await tester.tap(find.text('Settings'));
      await pumpUntilLoaded(tester);
      await tester.tap(find.text('How to play'));
      await tester.pump();
      expect(find.text('Welcome to Warmer'), findsOneWidget);
      expect(bar, findsNothing);
    });

    for (final (width, scale) in [(320.0, 1.0), (320.0, 1.3), (390.0, 1.0), (390.0, 1.3)]) {
      testWidgetsWithStorage('keeps Play in reach at ${width.toInt()}px, text x$scale', (tester) async {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildWarmerTheme(Brightness.light),
            home: Scaffold(
              bottomNavigationBar: DayReadyBar(
                day: '2026-12-31',
                lang: 'en',
                going: const {'hi-en'},
                onPlay: () => tapped = true,
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        // At 320px with larger text the bar is cramped, and says what to do first.
        expect(
          find.text((width - 32) / scale < 240
              ? "First finish Dec\u00a031 Hinglish, or it won't count once you tap Play. $_ready"
              : '$_ready Finish your Dec\u00a031 Hinglish game before you tap Play, '
                  "or it won't count."),
          findsOneWidget,
        );
        expect(
          (tester.getRect(play).top >= tester.getRect(find.byType(SingleChildScrollView)).bottom),
          (width - 32) / scale < 240,
        );
        await tester.tap(play);
        expect(tapped, isTrue);
      });
    }

    for (final going in [<String>{}, {'en'}, {'hi-en'}]) {
      testWidgetsWithStorage('fits 320px with text at 200% and is a live region: $going', (tester) async {
        // A 320x568 phone. The test font is much wider than the app's, so the long message scrolls.
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: buildWarmerTheme(Brightness.light),
            home: Scaffold(
              bottomNavigationBar: DayReadyBar(
                day: _first,
                lang: 'en',
                going: going,
                onPlay: () {},
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final message = tester.getSemantics(find.textContaining(_ready));
        expect(message.flagsCollection.isLiveRegion, isTrue);
        if (going.contains('en')) {
          expect(play, findsNothing);
        } else {
          expect(tester.getSize(play).height, greaterThanOrEqualTo(40));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          // Beside the short message; under the long one, which needs the whole width here.
          final window = tester.getRect(find.byType(SingleChildScrollView));
          expect(tester.getRect(play).top >= window.bottom, going.isNotEmpty);
        }
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        semantics.dispose();
      });
    }
  });
}
