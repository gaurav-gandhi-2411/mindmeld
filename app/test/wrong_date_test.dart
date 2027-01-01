/// A device date set back before the build must never open that day's puzzle: some old days are
/// kept out of the archive. The app says the date looks wrong, and loads nothing for the day.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/core/ready_signal.dart';
import 'package:mindmeld/features/puzzle/day_ready_bar.dart';
import 'package:mindmeld/features/puzzle/wrong_date.dart';
import 'package:mindmeld/main.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/join_service.dart';
import 'support/pump_until.dart';

const _build = '2027-01-01';
const _hidden = '2026-12-30';
const _past = '2026-12-26';
const _title = "Your device's date looks wrong";

/// Every answer is "ocean". [asked] has each day whose puzzle was requested.
class _Client extends PayloadClient {
  final asked = <String>[];

  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async => {_past};

  @override
  Future<PayloadResult> fetchOnboarding(String lang) async => _result(lang, '2026-06-12');

  @override
  Future<PayloadResult> fetch(String lang, String date) async {
    asked.add(date);
    return _result(lang, date);
  }

  PayloadResult _result(String lang, String date) {
    const salt = '7ca5996a071e2723';
    final json = jsonEncode({
      'v': 3,
      'lang': lang,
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
      'clue': 'Clue of $date',
      'maxGuesses': 10,
      'parGuesses': 4,
    });
    return PayloadResult(
      payload: PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json)))),
      source: PayloadSource.network,
      servedDate: date,
      requestedDate: date,
    );
  }
}

void main() {
  late Directory tmpDir;
  late DateTime now;
  late _Client client;
  late int ready;

  DateTime noon(String day) => DateTime.parse('$day 12:00:00');

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    client = _Client();
    ready = 0;
    resetAppReady();
    appReadySink = () => ready++;
    SharedPreferences.setMockInitialValues({});
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_wrong_date_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    resetAppReady();
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> waitFor(WidgetTester tester, Finder finder) =>
      pumpUntil(tester, () => finder.evaluate().isNotEmpty, '$finder');

  Future<void> open(
    WidgetTester tester,
    String today, {
    String build = _build,
    bool tutorial = false,
    String? joinCode,
    Size size = const Size(600, 3000),
    Finder? shows,
  }) async {
    now = noon(today);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WarmerApp(
        overrides: AppOverrides(
          payloadClient: client,
          skipOnboarding: !tutorial,
          now: () => now,
          buildDate: build,
          joinCode: joinCode,
          socialService: joinCode == null ? null : JoinService(),
        ),
      ),
    );
    await waitFor(tester, shows ?? find.text(_title));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
    await pumpUntilLoaded(tester);
  }

  Future<void> leaveAndReturn(WidgetTester tester, String today) async {
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    now = noon(today);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await pumpUntilLoaded(tester);
  }

  /// The 30 s look at the clock, while the app stays in front.
  Future<void> dayCheck(WidgetTester tester, String today) async {
    now = noon(today);
    await tester.pump(const Duration(seconds: 31));
    await pumpUntilLoaded(tester);
  }

  Finder clue(String day) => find.text('Clue of $day');

  Future<void> guess(WidgetTester tester, String word, Finder then) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Guess'));
    await tester.pump();
    await waitFor(tester, then);
    await pumpUntilLoaded(tester);
  }

  Future<PlayerStats> stats(WidgetTester tester) async =>
      (await tester.runAsync(() => AppPersistence.instance.loadStats('en')))!;

  Future<void> wonOn(WidgetTester tester, String day) => tester.runAsync(
        () => AppPersistence.instance.recordWin(lang: 'en', guessCount: 3, today: noon(day)),
      );

  test('wrong means more than one day before the build', () {
    expect(isDeviceDateWrong('2026-12-30', _build), isTrue);
    expect(isDeviceDateWrong('2026-12-31', _build), isFalse);
    expect(isDeviceDateWrong('2027-01-01', _build), isFalse);
    expect(isDeviceDateWrong('2099-01-01', _build), isFalse);
    // Across a month end in a leap year.
    expect(isDeviceDateWrong('2028-02-29', '2028-03-01'), isFalse);
    expect(isDeviceDateWrong('2028-02-28', '2028-03-01'), isTrue);
  });

  test('a malformed build date counts as the default: nobody locked out, no hidden day open', () {
    for (final bad in ['', 'today', '2027-1-1', '2027-13-01', '2027-02-30', '20270101']) {
      expect(isDeviceDateWrong(_hidden, bad), isTrue, reason: bad);
      expect(isDeviceDateWrong('2026-12-31', bad), isFalse, reason: bad);
    }
  });

  test('a build date earlier than the default counts as the default', () {
    for (final early in ['2026-12-31', '2026-12-01', '1970-01-01']) {
      expect(isDeviceDateWrong(_hidden, early), isTrue, reason: early);
      expect(isDeviceDateWrong('2026-12-31', early), isFalse, reason: early);
    }
    expect(isDeviceDateWrong('2027-01-01', '2027-01-03'), isTrue, reason: 'a later one counts');
  });

  test('the default covers every hidden day', () {
    expect(AppConfig.buildDate, AppConfig.defaultBuildDate);
    // The latest hidden day.
    expect(isDeviceDateWrong(_hidden, AppConfig.defaultBuildDate), isTrue);
  });

  test('the real app, which has no overrides, is always checked', () {
    expect(buildDateToCheck(null), AppConfig.buildDate);
    expect(buildDateToCheck(const AppOverrides()), AppConfig.buildDate);
    expect(buildDateToCheck(const AppOverrides(skipOnboarding: true)), AppConfig.buildDate);
    expect(buildDateToCheck(const AppOverrides(fixedDate: _past)), isNull);
    expect(buildDateToCheck(AppOverrides(now: DateTime.now)), isNull);
    expect(buildDateToCheck(const AppOverrides(fixedDate: _past, buildDate: _build)), _build);
    // main() starts the app without overrides.
    final main = File('lib/main.dart').readAsStringSync();
    final start = main.substring(main.indexOf('void main()'), main.indexOf('class WarmerApp'));
    expect(start, contains('runApp(WarmerApp('));
    expect(start, isNot(contains('overrides')));
  });

  for (final day in [_hidden, _past]) {
    testWidgetsWithStorage('on $day the message shows and nothing is loaded for the day', (tester) async {
      await open(tester, day);
      await pumpUntilLoaded(tester);
      final shown = day == _hidden ? 'Dec\u00a030,\u00a02026' : 'Dec\u00a026,\u00a02026';
      expect(
        find.text("It says $shown. Set the right date to play today's puzzle."),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(DayReadyBar), findsNothing);
      expect(client.asked, isEmpty);
      expect(ready, 1, reason: 'the loading screen must go');
    });
  }

  for (final day in ['2026-12-31', '2027-01-01', '2099-01-01']) {
    testWidgetsWithStorage('on $day the day plays', (tester) async {
      await open(tester, day, shows: clue(day));
      expect(find.text(_title), findsNothing);
    });
  }

  testWidgetsWithStorage('two days before a later build is wrong', (tester) async {
    await open(tester, '2027-03-08', build: '2027-03-10');
    expect(client.asked, isEmpty);
  });

  testWidgetsWithStorage('a malformed build date still plays today', (tester) async {
    await open(tester, '2027-01-02', build: 'nonsense', shows: clue('2027-01-02'));
  });

  testWidgetsWithStorage('a finished game saved on the day does not bring its result, in either language', (
    tester,
  ) async {
    for (final lang in ['en', 'hi-en']) {
      await tester.runAsync(
        () => AppPersistence.instance.saveDayState(
          DayState(
            date: _hidden,
            lang: lang,
            guesses: [const Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win)],
            hintsUsed: 0,
            won: true,
            gaveUp: false,
          ),
        ),
      );
    }
    await open(tester, _hidden);
    await pumpUntilLoaded(tester);
    await tap(tester, 'Settings');
    await tap(tester, 'Hinglish');
    await tap(tester, 'Puzzle');
    expect(find.text(_title), findsOneWidget);
    expect(find.text('OCEAN'), findsNothing);
    expect(client.asked, isEmpty);
  });

  testWidgetsWithStorage('clock put right, language switched before the day check: still no old result', (
    tester,
  ) async {
    await tester.runAsync(
      () => AppPersistence.instance.saveDayState(
        const DayState(
          date: _hidden,
          lang: 'hi-en',
          guesses: [Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win)],
          hintsUsed: 0,
          won: true,
          gaveUp: false,
        ),
      ),
    );
    await open(tester, _hidden);
    now = noon('2027-01-02');
    await tap(tester, 'Settings');
    await tap(tester, 'Hinglish');
    await tap(tester, 'Puzzle');
    expect(find.text('OCEAN'), findsNothing);
    expect(client.asked, isNot(contains(_hidden)));
  });

  testWidgetsWithStorage('the other tabs work, and a date set back does not end the streak', (tester) async {
    // Older than the wrong date too, so a check made with that date would end the streak.
    await wonOn(tester, '2026-12-20');
    await open(tester, _hidden);
    for (final tab in ['Practice', 'Stats', 'Friends', 'Settings']) {
      await tap(tester, tab);
      expect(tester.takeException(), isNull, reason: tab);
    }
    expect((await stats(tester)).currentStreak, 1);
    expect(client.asked, isEmpty);
  });

  testWidgetsWithStorage('Try again does nothing until the clock is right, then plays with the streak', (
    tester,
  ) async {
    await wonOn(tester, '2027-01-01');
    await open(tester, _hidden);
    await tap(tester, 'Try again');
    expect(find.text(_title), findsOneWidget);
    expect(client.asked, isEmpty);

    now = noon('2027-01-02');
    await tap(tester, 'Try again');
    // At once, not waitFor: waiting long enough would let the 30 s day check do it.
    expect(clue('2027-01-02'), findsOneWidget);
    await guess(tester, 'ocean', find.widgetWithText(AppBar, 'You got it!'));
    expect((await stats(tester)).currentStreak, 2);
    expect(client.asked, isNot(contains(_hidden)));
  });

  testWidgetsWithStorage('correcting the clock and returning brings today', (tester) async {
    await open(tester, _hidden);
    await leaveAndReturn(tester, '2027-01-02');
    expect(clue('2027-01-02'), findsOneWidget);
    expect(find.text(_title), findsNothing);
    expect(find.byType(DayReadyBar), findsNothing);
  });

  testWidgetsWithStorage('a guess saved on the wrong day does not hold the message over midnight', (
    tester,
  ) async {
    await tester.runAsync(
      () => AppPersistence.instance.saveDayState(
        DayState(
          date: _hidden,
          lang: 'en',
          guesses: [
            const Guess(word: 'sea', rank: 2, similarity: 0.9, band: TemperatureBand.scorching),
          ],
          hintsUsed: 0,
          won: false,
          gaveUp: false,
        ),
      ),
    );
    await open(tester, _hidden);
    // Two minutes away, across the midnight into the first good day.
    now = DateTime(2026, 12, 30, 23, 59);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    now = DateTime(2026, 12, 31, 0, 1);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await pumpUntilLoaded(tester);
    expect(clue('2026-12-31'), findsOneWidget);
    expect(find.byType(DayReadyBar), findsNothing);
  });

  testWidgetsWithStorage('in front, the day check follows the clock, with no bar over the message', (
    tester,
  ) async {
    // A guess saved on the wrong day: a going game would put the midnight bar up.
    await tester.runAsync(
      () => AppPersistence.instance.saveDayState(
        DayState(
          date: _past,
          lang: 'en',
          guesses: [const Guess(word: 'sea', rank: 2, similarity: 0.9, band: TemperatureBand.scorching)],
          hintsUsed: 0,
          won: false,
          gaveUp: false,
        ),
      ),
    );
    await open(tester, _past);
    await dayCheck(tester, _hidden);
    expect(find.textContaining('Dec\u00a030'), findsOneWidget);
    expect(find.byType(DayReadyBar), findsNothing);
    expect(client.asked, isEmpty);

    await dayCheck(tester, '2027-01-02');
    await waitFor(tester, clue('2027-01-02'));
    expect(find.byType(DayReadyBar), findsNothing);
  });

  testWidgetsWithStorage('a clock set back while the board is open keeps that board', (tester) async {
    await open(tester, '2027-01-02', shows: clue('2027-01-02'));
    await guess(tester, 'sea', find.text('Give up'));
    await leaveAndReturn(tester, _hidden);
    await dayCheck(tester, _hidden);
    expect(clue('2027-01-02'), findsOneWidget);
    expect(find.text(_title), findsNothing);
    expect(find.byType(DayReadyBar), findsNothing);
    expect(client.asked, isNot(contains(_hidden)));
  });

  testWidgetsWithStorage('the bar up at a clock set back cannot open the old day', (tester) async {
    await open(tester, '2027-01-02', shows: clue('2027-01-02'));
    await dayCheck(tester, '2027-01-03');
    await waitFor(tester, find.byType(DayReadyBar));
    now = noon(_hidden);
    await tap(tester, 'Play');
    expect(clue('2027-01-02'), findsOneWidget);
    expect(find.text(_title), findsNothing);
    expect(client.asked, isNot(contains(_hidden)));
  });

  testWidgetsWithStorage('after the tutorial the message follows', (tester) async {
    await open(tester, _hidden, tutorial: true, shows: find.text('Learn to play'));
    await tap(tester, "Skip to today's puzzle");
    await waitFor(tester, find.text(_title));
    expect(client.asked, isEmpty);
  });

  testWidgetsWithStorage('a clock set back during the tutorial keeps the good day', (tester) async {
    await open(tester, '2027-01-02', tutorial: true, shows: find.text('Learn to play'));
    now = noon(_hidden);
    await tap(tester, "Skip to today's puzzle");
    await waitFor(tester, clue('2027-01-02'));
    expect(client.asked, isNot(contains(_hidden)));
  });

  testWidgetsWithStorage('after the join screen the message follows', (tester) async {
    await open(tester, _hidden, joinCode: 'ABCDEF', shows: find.text('Join group'));
    await tester.tap(find.byIcon(Icons.close));
    await waitFor(tester, find.text(_title));
    expect(client.asked, isEmpty);
  });

  testWidgetsWithStorage('fits 320 px at 200% text, with a heading', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final semantics = tester.ensureSemantics();
    await open(tester, _hidden, size: const Size(320, 568));
    await pumpUntilLoaded(tester);
    expect(tester.takeException(), isNull);
    expect(
      tester.getSemantics(find.text(_title)),
      matchesSemantics(label: _title, isHeader: true),
    );
    await tester.ensureVisible(find.text('Try again'));
    expect(find.text('Try again').hitTestable(), findsOneWidget);
    semantics.dispose();
  });
}
