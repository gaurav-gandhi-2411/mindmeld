/// A day on which the real puzzle never became available neither breaks a streak nor spends a
/// freeze. The device notes such days when the app is opened on them, and reads the rest from the
/// published list. Days are counted by the calendar, not in spans of 24 hours.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/core/streak_days.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/features/stats/stats_screen.dart';
import 'package:mindmeld/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pump_until.dart';
import 'test_helpers.dart';

class _NoAssets extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw Exception('Asset not found: $key');
}

final _bytes = File('assets/payloads/en/2026-06-12.json.gz').readAsBytesSync();

/// The payload host: [files] are the days whose puzzle it serves, [listed] the manifest's days with
/// their archive flag (null: no manifest).
class _Server {
  _Server({this.files = const {}, this.listed});

  Set<String> files;
  Map<String, bool>? listed;
  int missStatus = 404;
  bool offline = false;
  int listReads = 0;

  /// Holds the manifest back until completed.
  Completer<void>? listGate;

  late final PayloadClient client = PayloadClient(
    baseUrl: 'https://example.com/payloads',
    assetBundle: _NoAssets(),
    httpClient: MockClient((request) async {
      if (offline) throw http.ClientException('offline');
      final file = request.url.pathSegments.last;
      if (file == 'manifest.json') {
        listReads++;
        await listGate?.future;
        final days = listed;
        if (days == null) return http.Response('Not Found', 404);
        final list = [
          for (final d in days.entries) {'date': d.key, 'archive': d.value},
        ];
        return http.Response(
          jsonEncode({
            'langs': {
              'en': {'days': list},
              'hi-en': {'days': list},
            },
          }),
          200,
        );
      }
      return files.contains(file.replaceAll('.json.gz', ''))
          ? http.Response.bytes(_bytes, 200)
          : http.Response('Not Found', missStatus);
    }),
  );
}

/// A manifest of December 2026 without [gaps].
Map<String, bool> _december({Set<int> gaps = const {}}) => {
      for (var day = 20; day <= 31; day++)
        if (!gaps.contains(day)) '2026-12-$day': true,
    };

DateTime _dec(int day) => DateTime(2026, 12, day);

void main() {
  late AppPersistence db;
  late Directory tmpDir;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initSqfliteFfi);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    (db, tmpDir) = await openTestDb();
  });

  tearDown(() => closeTestDb(db, tmpDir));

  Future<PlayerStats> win(DateTime day, [String lang = 'en']) =>
      db.recordWin(lang: lang, guessCount: 3, today: day);

  /// Wins on [from] days up to and including [to], all in December 2026.
  Future<void> winDays(int from, int to, [String lang = 'en']) async {
    for (var day = from; day <= to; day++) {
      await win(_dec(day), lang);
    }
  }

  group('counting days', () {
    // The dates on which New York and London change their clocks; see the PR for the run of this
    // file's arithmetic compiled to JavaScript in those zones.
    for (final (from, to, missed) in [
      ('2027-03-14', '2027-03-15', 0),
      ('2027-03-13', '2027-03-15', 1),
      ('2027-03-27', '2027-03-29', 1),
      ('2027-03-28', '2027-03-29', 0),
      ('2027-11-06', '2027-11-08', 1),
      ('2026-12-31', '2027-01-01', 0),
      ('2026-12-30', '2027-01-02', 2),
      ('2027-01-02', '2027-01-02', 0),
      ('2027-01-05', '2027-01-02', 0),
    ]) {
      test('$from to $to: $missed missed', () {
        expect(missedDays(DateTime.parse(from), DateTime.parse(to)), missed);
      });
    }

    test('times of day do not count, and days without a puzzle are left out', () {
      final late = DateTime(2026, 12, 28, 23, 59);
      final early = DateTime(2026, 12, 31, 0, 1);
      expect(calendarDays(late, early), 3);
      expect(daysBetween(late, early), ['2026-12-29', '2026-12-30']);
      expect(missedDays(late, early, {'2026-12-29'}), 1);
      expect(missedDays(late, early, {'2026-12-29', '2026-12-30'}), 0);
    });
  });

  group('days noted on opening the app', () {
    test('win, outage, win: the streak goes up by one', () async {
      await win(_dec(28));
      await db.noteNoPuzzleDays('en', add: ['2026-12-29']);
      expect((await win(_dec(30))).currentStreak, 2);
    });

    test('two outage days', () async {
      await win(_dec(28));
      await db.noteNoPuzzleDays('en', add: ['2026-12-29', '2026-12-30']);
      expect((await win(_dec(31))).currentStreak, 2);
    });

    test('a save from before this has no list: a gap still resets', () async {
      await win(_dec(28));
      expect(await db.noPuzzleDays('en'), isEmpty);
      expect((await win(_dec(30))).currentStreak, 1);
    });

    test('a corrupt list is ignored and then written over', () async {
      SharedPreferences.setMockInitialValues({'no_puzzle_days_en': 'not a list'});
      await win(_dec(28));
      expect(await db.noPuzzleDays('en'), isEmpty);
      expect((await db.rescueStreakOrReset(lang: 'en', today: _dec(29))).stats.currentStreak, 1);
      await db.noteNoPuzzleDays('en', add: ['2026-12-29']);
      expect(await db.noPuzzleDays('en'), {'2026-12-29'});
      SharedPreferences.setMockInitialValues({
        'no_puzzle_days_en': ['zzz', '2026-12-29', ''],
      });
      expect(await db.noPuzzleDays('en'), {'2026-12-29'});
    });

    test('only the newest $maxNoPuzzleDays are kept', () async {
      expect(maxNoPuzzleDays, 400);
      final days = [
        for (var i = 0; i < maxNoPuzzleDays + 5; i++)
          DateTime.utc(2027, 1, 1 + i).toIso8601String().substring(0, 10),
      ];
      await db.noteNoPuzzleDays('en', add: days.reversed);
      expect(await db.noPuzzleDays('en'), days.sublist(5).toSet());
    });

    test('each language has its own', () async {
      await win(_dec(28));
      await win(_dec(28), 'hi-en');
      await db.noteNoPuzzleDays('en', add: ['2026-12-29']);
      expect((await win(_dec(30))).currentStreak, 2);
      expect((await win(_dec(30), 'hi-en')).currentStreak, 1);
    });

    test('a loss after an outage day ended a running streak', () async {
      await win(_dec(28));
      await db.noteNoPuzzleDays('en', add: ['2026-12-29']);
      await db.recordLoss(lang: 'en', date: '2026-12-30');
      expect(await db.streakEndedOn('en', '2026-12-30'), isTrue);
    });

    for (final freeze in [false, true]) {
      final held = freeze ? 'with' : 'without';
      for (final byStats in [false, true]) {
        final where = byStats ? 'Stats' : 'a win';
        test('an outage day and a missed day, $held a freeze, seen by $where', () async {
          // Seven wins in a row earn one freeze.
          await winDays(freeze ? 21 : 27, 27);
          await db.noteNoPuzzleDays('en', add: ['2026-12-28']);
          final before = (await db.loadStats('en')).currentStreak;
          if (byStats) {
            final result = await db.rescueStreakOrReset(lang: 'en', today: _dec(30));
            expect(result.rescued, freeze);
            expect(result.stats.currentStreak, freeze ? before : 0);
          }
          final after = await win(_dec(30));
          expect(after.currentStreak, freeze ? before + 1 : 1);
          expect(after.streakFreezes, 0);
        });
      }
    }

    test('an outage day alone spends no freeze', () async {
      await winDays(21, 27);
      await db.noteNoPuzzleDays('en', add: ['2026-12-28']);
      final result = await db.rescueStreakOrReset(lang: 'en', today: _dec(29));
      expect((result.rescued, result.stats.streakFreezes), (false, 1));
      final after = await win(_dec(29));
      expect((after.currentStreak, after.streakFreezes), (8, 1));
    });
  });

  group('days read from the published list', () {
    Future<bool> check(_Server server, int today) =>
        db.checkPublishedDays('en', _dec(today), server.client.publishedDates);

    test('an unopened outage day is not missed', () async {
      await win(_dec(28));
      expect(await check(_Server(listed: _december(gaps: {29})), 30), isTrue);
      expect((await win(_dec(30))).currentStreak, 2);
    });

    test('two of them, through the Stats check', () async {
      await win(_dec(28));
      final result = await db.rescueStreakOrReset(
        lang: 'en',
        today: _dec(31),
        published: _Server(listed: _december(gaps: {29, 30})).client.publishedDates,
      );
      expect(result.stats.currentStreak, 1);
      expect((await win(_dec(31))).currentStreak, 2);
    });

    test('a day kept out of the archive did have a puzzle', () async {
      await win(_dec(28));
      final server = _Server(listed: {..._december(), '2026-12-29': false});
      final result = await db.rescueStreakOrReset(
          lang: 'en', today: _dec(30), published: server.client.publishedDates);
      expect(result.stats.currentStreak, 0);
    });

    test('days after the list ends had no puzzle; days before it starts are missed', () async {
      await win(_dec(28));
      await check(_Server(listed: {'2026-12-28': true}), 31);
      expect(await db.noPuzzleDays('en'), {'2026-12-29', '2026-12-30'});

      await win(_dec(28), 'hi-en');
      await db.checkPublishedDays(
          'hi-en', _dec(31), _Server(listed: {'2026-12-30': true}).client.publishedDates);
      expect(await db.noPuzzleDays('hi-en'), isEmpty, reason: 'nothing known of the 29th');
    });

    test('is read only for a running streak with days left to explain, and once at a time',
        () async {
      final server = _Server(listed: _december());
      await check(server, 30); // No streak.
      await win(_dec(28));
      await check(server, 29); // No day between.
      await db.noteNoPuzzleDays('en', add: ['2026-12-29']);
      await check(server, 30); // Already noted.
      expect(server.listReads, 0);
      await Future.wait([check(server, 31), check(server, 31)]);
      expect(server.listReads, 1);
    });

    test('unreadable: Stats leaves everything as it was, and decides at the next chance', () async {
      await winDays(21, 27);
      final server = _Server();
      final published = server.client.publishedDates;
      // A freeze would cover one missed day, and two would end the streak: neither now.
      for (final today in [29, 30]) {
        final result =
            await db.rescueStreakOrReset(lang: 'en', today: _dec(today), published: published);
        expect((result.stats.currentStreak, result.stats.streakFreezes), (7, 1));
        expect(await db.loadLastWinDate('en'), _dec(27));
      }
      server.listed = _december();
      final result =
          await db.rescueStreakOrReset(lang: 'en', today: _dec(30), published: published);
      expect((result.stats.currentStreak, result.stats.streakFreezes), (0, 1));
    });

    test('unreadable at a win: the streak goes on, and the freeze stays', () async {
      await winDays(21, 27);
      expect(await check(_Server(), 30), isFalse);
      final after = await win(_dec(30));
      expect((after.currentStreak, after.streakFreezes), (8, 1));
    });

    test('still being read at a win: the streak goes on', () async {
      await win(_dec(28));
      final server = _Server(listed: _december())..listGate = Completer<void>();
      final lookup = check(server, 30);
      expect((await win(_dec(30))).currentStreak, 2);
      server.listGate!.complete();
      await lookup;
    });

    test('a failed lookup is forgotten once one succeeds', () async {
      await win(_dec(28));
      final server = _Server();
      await check(server, 30);
      server.listed = _december();
      await check(server, 30);
      expect((await win(_dec(30))).currentStreak, 1);
    });

    test('a loss while it is unreadable still says the streak ended', () async {
      await win(_dec(28));
      await check(_Server(), 30);
      await db.recordLoss(lang: 'en', date: '2026-12-30');
      expect(await db.streakEndedOn('en', '2026-12-30'), isTrue);
    });
  });

  group('the client', () {
    test('says when the server answered without the puzzle', () async {
      for (final status in [404, 500, 503]) {
        final server = _Server()..missStatus = status;
        await expectLater(
            server.client.fetch('en', '2026-12-30'), throwsA(isA<NoPuzzleForDay>()),
            reason: '$status');
      }
      // A file that is there but holds no puzzle.
      final broken = PayloadClient(
        assetBundle: _NoAssets(),
        httpClient: MockClient((_) async => http.Response('<html>', 200)),
      );
      await expectLater(broken.fetch('en', '2026-12-30'), throwsA(isA<NoPuzzleForDay>()));
    });

    test('and not when there was no answer', () async {
      final server = _Server()..offline = true;
      await expectLater(
        server.client.fetch('en', '2026-12-30'),
        throwsA(isNot(isA<NoPuzzleForDay>())),
      );
    });
  });

  group('the board and the Stats tab', () {
    const today = '2026-12-30';
    final answer = PayloadCodec.decodeSecret(PayloadCodec.decode(_bytes));

    Future<void> pumpBoard(WidgetTester tester, _Server server, {bool practice = false}) async {
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: PuzzleScreen(
          lang: 'en',
          date: today,
          isPractice: practice,
          onWin: () {},
          onLoss: () {},
          payloadClient: server.client,
        ),
      ));
      await pumpUntilLoaded(tester);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    }

    Future<Set<String>> noted(WidgetTester tester) async =>
        (await tester.runAsync(() => db.noPuzzleDays('en')))!;

    Future<int> streak(WidgetTester tester) async =>
        (await tester.runAsync(() => db.loadStats('en')))!.currentStreak;

    /// Waits for stored state, which no widget shows.
    Future<void> untilStored(
        WidgetTester tester, Future<bool> Function() done, String what) async {
      for (var i = 0; i < 200; i++) {
        if ((await tester.runAsync(done))!) return;
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      fail('timed out waiting for $what');
    }

    Future<void> untilNoted(WidgetTester tester, Set<String> days) => untilStored(
        tester, () async => setEquals(await db.noPuzzleDays('en'), days), 'the days $days');

    testWidgets('a stand-in notes the day; the real puzzle takes that back', (tester) async {
      final server = _Server(files: {'2026-12-29'}, listed: {'2026-12-29': true});
      await pumpBoard(tester, server);
      expect(find.byKey(const Key('fallback-puzzle-label')), findsOneWidget);
      expect(await noted(tester), {today});

      server.files = {'2026-12-29', today};
      await pumpBoard(tester, server);
      expect(find.byKey(const Key('fallback-puzzle-label')), findsNothing);
      expect(await noted(tester), isEmpty);
      // Not played after all: the day is missed.
      await tester.runAsync(() => win(_dec(29)));
      final result =
          await tester.runAsync(() => db.rescueStreakOrReset(lang: 'en', today: _dec(31)));
      expect(result!.stats.currentStreak, 0);
    });

    for (final (what, offline) in [('a server error', false), ('no connection', true)]) {
      testWidgets('a load that fails with $what ${offline ? 'is a missed day' : 'notes the day'}',
          (tester) async {
        await pumpBoard(
            tester,
            _Server()
              ..missStatus = 503
              ..offline = offline);
        expect(find.text('Retry'), findsOneWidget);
        expect(await noted(tester), offline ? isEmpty : {today});
      });
    }

    testWidgets('a replay notes nothing', (tester) async {
      await pumpBoard(tester, _Server()..missStatus = 503, practice: true);
      expect(find.text('Retry'), findsOneWidget);
      expect(await noted(tester), isEmpty);
    });

    // No Stats tab here: the board reads the list itself, before the win needs it.
    testWidgets('a win after an unopened outage day adds to the streak', (tester) async {
      await tester.runAsync(() => win(_dec(28)));
      await pumpBoard(tester, _Server(files: {today}, listed: _december(gaps: {29})));
      await untilNoted(tester, {'2026-12-29'});
      await tester.enterText(find.byType(TextField), answer);
      await tester.tap(find.text('Guess'));
      for (var i = 0; i < 40 && await streak(tester) == 1; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(await streak(tester), 2);
      await tester.pump(const Duration(seconds: 2));
    });

    Future<void> pumpStats(WidgetTester tester, _Server server) async {
      await tester.pumpWidget(MaterialApp(
        home: StatsScreen(lang: 'en', today: _dec(30), payloadClient: server.client),
      ));
      await pumpUntilLoaded(tester);
    }

    for (final (name, gaps, manifest, left) in [
      ('keeps a streak through an unopened outage day', {29}, true, 1),
      ('ends it after a missed day', <int>{}, true, 0),
      ('leaves it while the list is unreadable', <int>{}, false, 1),
    ]) {
      testWidgets('Stats $name', (tester) async {
        await tester.runAsync(() => win(_dec(28)));
        await pumpStats(tester, _Server(listed: manifest ? _december(gaps: gaps) : null));
        expect(await streak(tester), left);
      });
    }

    testWidgets('Stats counts a day kept out of the archive as one with a puzzle', (tester) async {
      await tester.runAsync(() => win(_dec(28)));
      await pumpStats(tester, _Server(listed: {..._december(), '2026-12-29': false}));
      expect(await streak(tester), 0);
    });

    Widget stats(_Server server, String lang, {bool active = true}) => MaterialApp(
          home: StatsScreen(
              lang: lang, today: _dec(30), active: active, payloadClient: server.client),
        );

    /// Gives a late answer the time to reach the screen, for checks that nothing changes.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    final spinner = find.byType(CircularProgressIndicator);

    testWidgets('a slow answer for the language left behind is not shown', (tester) async {
      await tester.runAsync(() => winDays(21, 27));
      final server = _Server(listed: _december())..listGate = Completer<void>();
      await tester.pumpWidget(stats(server, 'en'));
      await pumpUntil(tester, () => server.listReads == 1, 'the English lookup');
      await tester.pumpWidget(stats(server, 'hi-en'));
      await pumpUntil(
          tester, () => find.text('No wins yet').evaluate().isNotEmpty, 'the Hinglish figures');
      server.listGate!.complete();
      await untilStored(tester, () async => (await db.loadStats('en')).currentStreak == 0,
          'the English answer');
      await settle(tester);
      expect(find.text('No wins yet'), findsOneWidget);
      expect(find.text('7'), findsNothing);
    });

    testWidgets('a language change shows loading, not the other figures', (tester) async {
      // English has no running streak, so it loads at once; Hinglish has to wait for the list.
      await tester.runAsync(() async {
        await winDays(21, 27);
        await db.recordLoss(lang: 'en');
        await win(_dec(28), 'hi-en');
      });
      final server = _Server(listed: _december())..listGate = Completer<void>();
      await tester.pumpWidget(stats(server, 'en'));
      await pumpUntil(tester, () => find.text('8').evaluate().isNotEmpty, 'English played');
      await tester.pumpWidget(stats(server, 'hi-en'));
      await pumpUntil(tester, () => server.listReads == 1, 'the Hinglish lookup');
      expect(spinner, findsOneWidget);
      expect(find.text('8'), findsNothing);
      server.listGate!.complete();
      await pumpUntilLoaded(tester);
      expect(find.text('Played'), findsOneWidget);
    });

    testWidgets('reopening the tab keeps the figures while the list is read', (tester) async {
      await tester.runAsync(() => win(_dec(28)));
      final server = _Server();
      await tester.pumpWidget(stats(server, 'en'));
      await pumpUntilLoaded(tester);
      server.listGate = Completer<void>();
      await tester.pumpWidget(stats(server, 'en', active: false));
      await tester.pumpWidget(stats(server, 'en'));
      await pumpUntil(tester, () => server.listReads == 2, 'the second lookup');
      expect(spinner, findsNothing);
      expect(find.text('Played'), findsOneWidget);
      server.listGate!.complete();
      await settle(tester);
    });

    testWidgets('at start-up the app reads the list once, and keeps the streak', (tester) async {
      await tester.runAsync(() => win(_dec(28)));
      final server = _Server(files: {today}, listed: _december(gaps: {29}))
        ..listGate = Completer<void>();
      await tester.pumpWidget(WarmerApp(
        overrides: AppOverrides(
            payloadClient: server.client, skipOnboarding: true, fixedDate: today),
      ));
      await pumpUntil(tester, () => find.byType(TextField).evaluate().isNotEmpty, 'the board');
      await pumpUntil(tester, () => server.listReads > 0, 'the lookup');
      await settle(tester); // The other caller joins it.
      server.listGate!.complete();
      await untilNoted(tester, {'2026-12-29'});
      await settle(tester);
      expect(server.listReads, 1);
      expect(await streak(tester), 1);
    });
  });
}
