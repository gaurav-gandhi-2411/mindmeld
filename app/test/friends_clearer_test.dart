/// One guess count everywhere, a join that says what happened and shows the group, and a
/// leaderboard that hides nobody and ranks only those who played.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/social/group_leaderboard_screen.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/main.dart';
import 'package:mindmeld/social/social_client.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _date = '2099-01-01';
const _yesterday = '2098-12-31';

/// "ocean" is the answer and "sea" is rank 2; the bot solves on its third turn.
DailyPayload _payload() {
  const salt = '7ca5996a071e2723';
  final ocean = PayloadCodec.hashWord('ocean', salt);
  final sea = PayloadCodec.hashWord('sea', salt);
  const tier = '{"path":[{"rank":50,"band":2},{"rank":9,"band":1},{"rank":1,"band":0}],"solveAt":3}';
  final json = '''{
    "v":3,"lang":"en","date":"$_date",
    "model":"test","n":10000,"salt":"$salt",
    "words":{"$ocean":[1,65535],"$sea":[2,60000]},
    "hints":[[2,"sea"]],
    "s":"TbCpaqQ=",
    "rival":{"even":$tier,"chill":$tier,"sharp":$tier},
    "parGuesses":3,
    "maxGuesses":10
  }''';
  return PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
}

class _FixedClient extends PayloadClient {
  _FixedClient(this._fixed);
  final DailyPayload _fixed;

  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async =>
      {_yesterday, _date};

  @override
  Future<PayloadResult> fetch(String lang, String date) =>
      Future.value(PayloadResult(payload: _fixed, source: PayloadSource.bundledAsset));
}

/// One group, "Crew", in memory. [results] holds the day's results by member.
class _Server extends Fake implements SocialClient {
  _Server({
    this.members = const ['ann'],
    Map<String, LeaderboardEntry>? results,
    this.joinFails = false,
  }) : results = results ?? {};

  List<String> members;
  final Map<String, LeaderboardEntry> results;
  final bool joinFails;

  SocialGroup get _crew => SocialGroup(
        id: 'g',
        name: 'Crew',
        code: 'CODE23',
        createdBy: 'ann',
        memberUids: [...members],
      );

  @override
  String? get currentUid => 'me';

  @override
  Future<String> signInAnonymously() async => 'me';

  @override
  Future<void> setDisplayName({required String uid, required String displayName}) async {}

  @override
  Future<String?> getDisplayName(String uid) async => uid[0].toUpperCase() + uid.substring(1);

  @override
  Future<String?> resolveCode(String code) async => 'g';

  @override
  Future<SocialGroup?> previewGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async =>
      _crew;

  @override
  Future<void> joinGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    if (joinFails) throw StateError('unavailable');
    if (!members.contains(uid)) members = [...members, uid];
  }

  @override
  Future<SocialGroup?> getGroup(String groupId) async => _crew;

  @override
  Future<SocialGroup> createGroup({required String uid, required String name}) async {
    members = [uid];
    return _crew;
  }

  @override
  Future<void> writeResult({
    required String groupId,
    required String date,
    required String uid,
    required String displayName,
    required String outcome,
    required int guessesUsed,
    required int par,
    required int scoreVsPar,
    required String lang,
  }) async =>
      results[uid] = _result(uid, outcome, guessesUsed, lang);

  @override
  Future<List<SocialGroup>> myGroups(String uid) async => members.contains(uid) ? [_crew] : [];

  @override
  Future<Map<String, LeaderboardEntry>> fetchResults({
    required String groupId,
    required String date,
  }) async =>
      results;
}

SocialService _service(_Server server) => SocialService(
      client: server,
      firebaseInitializer: () async => true,
      now: () => DateTime.parse(_date),
    );

LeaderboardEntry _result(String uid, String outcome, int guesses, String lang) => LeaderboardEntry(
      uid: uid,
      displayName: uid[0].toUpperCase() + uid.substring(1),
      played: true,
      outcome: outcome,
      guessesUsed: guesses,
      par: 3,
      scoreVsPar: guesses - 3,
      lang: lang,
    );

void main() {
  late Directory tmpDir;
  late String dbPath;
  String? copied;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'social_display_name': 'Me'});
    copied = null;
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_friends_');
    dbPath = p.join(tmpDir.path, 'test.db');
    await AppPersistence.instance.init(dbPath: dbPath);
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  /// Boots the app on a screen tall enough for every button, with the clipboard captured.
  Future<void> boot(WidgetTester tester, {String? joinCode, _Server? server}) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.pumpWidget(WarmerApp(
      overrides: AppOverrides(
        fixedDate: _date,
        lang: 'en',
        dbPath: dbPath,
        skipOnboarding: true,
        payloadClient: _FixedClient(_payload()),
        joinCode: joinCode,
        socialService: server == null ? null : _service(server),
      ),
    ));
    await pumpUntilLoaded(tester);
    await pumpUntilLoaded(tester);
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('2 guesses and 1 hint read as 3 on every screen', (tester) async {
    await tester.runAsync(() async {
      DayState day(String date, {required bool won}) => DayState(
            date: date,
            lang: 'en',
            guesses: [
              const Guess(word: 'sea', rank: 2, similarity: 0.9, band: TemperatureBand.scorching),
              if (won)
                const Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win),
            ],
            hintsUsed: 1,
            won: won,
            gaveUp: false,
          );
      await AppPersistence.instance.saveDayState(day(_date, won: false));
      await AppPersistence.instance.saveDayState(day(_yesterday, won: true));
    });
    await boot(tester);

    // Board and bot strip, one guess and one hint in.
    expect(find.text('2/10 · 8 left'), findsOneWidget);
    expect(find.text('You 2 · Bot ?'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ocean');
    await tester.tap(find.text('Guess'));
    await tester.pump();
    await pumpUntil(tester, () => find.text('Copy & Share').evaluate().isNotEmpty, 'the win');

    expect(find.textContaining('· 3 guesses (1 was a hint)'), findsOneWidget);
    // The bot needed three, so the hint turns a win over it into a tie.
    expect(find.textContaining('Par  Tied Ember'), findsOneWidget);
    expect(find.text('3/10 guesses (1 was a hint) · Par · Tied the bot'), findsOneWidget);

    await tester.tap(find.text('Copy & Share'));
    await pumpUntil(tester, () => copied != null, 'the copied text');
    expect(copied, contains('\n3/10 (1 was a hint) · Par · Tied the bot 🤖=\n'));
    expect(copied, isNot(contains('ocean')));
    await tester.tap(find.text('Close'));
    await tester.pump();

    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    // What Friends will be sent, and so what the leaderboard shows as "Won in 3".
    expect(prefs!.getString('social_unposted_results'), contains('"guessesUsed":3'));

    final stats = await tester.runAsync(() => AppPersistence.instance.loadStats('en'));
    expect(stats!.guessDistribution, {'3': 1});

    await tab(tester, 'Practice');
    await pumpUntil(
        tester, () => find.textContaining('Solved in').evaluate().isNotEmpty, 'the past days');
    expect(find.textContaining('Solved in 3'), findsOneWidget);
  });

  group('joining', () {
    const joined = 'You joined "Crew".';
    const already = 'You\'re already in "Crew".';

    for (final (name, members, message) in [
      ('a new member', ['ann'], joined),
      ('a member already', ['ann', 'me'], already),
    ]) {
      testWidgets('by link, $name: told so, on the group page over Friends', (tester) async {
        await boot(tester, joinCode: 'CODE23', server: _Server(members: members));
        await tester.tap(find.widgetWithText(FilledButton, 'Join group'));
        await pumpUntil(
            tester, () => find.byType(GroupLeaderboardScreen).evaluate().isNotEmpty, 'the group');
        await pumpUntil(tester, () => true, 'the route');
        await tester.pump(const Duration(seconds: 1));
        expect(find.text(message), findsOneWidget);

        await tester.pageBack();
        await pumpUntil(tester, () => true, 'the route');
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Play with friends'), findsOneWidget);
        expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 4);
      });

      testWidgets('by code, $name: told so, on the group page', (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: SocialHomeScreen(
              date: _date, socialService: _service(_Server(members: members))),
        ));
        await pumpUntil(tester, () => true, 'the route');
        await tester.pump(const Duration(seconds: 1));
        // A member's list is already up, with the join button floating over it.
        await tester.tap(members.contains('me')
            ? find.byTooltip('Join a group')
            : find.widgetWithText(OutlinedButton, 'Join a group'));
        await pumpUntil(tester, () => true, 'the route');
        await tester.pump(const Duration(seconds: 1));
        await tester.enterText(find.byType(TextField), 'CODE23');
        await tester.tap(find.widgetWithText(FilledButton, 'Join'));
        await pumpUntil(tester, () => true, 'the route');
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(GroupLeaderboardScreen), findsOneWidget);
        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('a join from a link that fails claims nothing', (tester) async {
      await boot(tester, joinCode: 'CODE23', server: _Server(joinFails: true));
      await tester.tap(find.widgetWithText(FilledButton, 'Join group'));
      await pumpUntil(tester, () => find.textContaining("Couldn't join").evaluate().isNotEmpty, 'the refusal');
      expect(find.textContaining("Couldn't join"), findsOneWidget);
      expect(find.text(joined), findsNothing);
      expect(find.byType(GroupLeaderboardScreen), findsNothing);
    });

    testWidgets('a join by code that fails claims nothing', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: SocialHomeScreen(date: _date, socialService: _service(_Server(joinFails: true))),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Join a group'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'CODE23');
      await tester.tap(find.widgetWithText(FilledButton, 'Join'));
      await tester.pumpAndSettle();
      expect(find.textContaining("Couldn't join"), findsOneWidget);
      expect(find.text(joined), findsNothing);
      expect(find.byType(GroupLeaderboardScreen), findsNothing);
    });
  });

  group('finished today before using Friends: own row is there at once', () {
    const own = 'Won in 1 (-2 vs par) · English';

    Future<void> expectOwnRow(WidgetTester tester) async {
      await pumpUntil(tester, () => find.text(own).evaluate().isNotEmpty, 'the own row');
      expect(find.text('Not played yet'), findsNothing);
    }

    for (final creating in [true, false]) {
      testWidgets(creating ? 'after creating a group' : 'after joining by code', (tester) async {
        SharedPreferences.setMockInitialValues({});
        // A new group has only its creator; the other one has a member who has not played.
        final server = _Server(members: creating ? [] : ['me2']);
        if (!creating) server.results['me2'] = _result('me2', 'loss', 10, 'en');
        await boot(tester, server: server);
        await tester.enterText(find.byType(TextField), 'ocean');
        await tester.tap(find.text('Guess'));
        await tester.pump();
        await pumpUntil(
            tester, () => find.text('Copy & Share').evaluate().isNotEmpty, 'the win');

        Future<void> step(Finder button) async {
          await tester.tap(button);
          await pumpUntil(tester, () => true, 'the next step');
          await tester.pump(const Duration(seconds: 1));
        }

        Future<void> answer(String text) async {
          await tester.enterText(find.byType(TextField).last, text);
          await step(find.byType(FilledButton).last);
        }

        await tab(tester, 'Friends');
        await pumpUntil(
            tester, () => find.text('Create a group').evaluate().isNotEmpty, 'Friends');
        await step(find.text(creating ? 'Create a group' : 'Join a group'));
        await answer(creating ? 'Crew' : 'CODE23');
        await answer('Me'); // the player's own name
        if (creating) await step(find.text('View leaderboard'));
        await expectOwnRow(tester);
      });
    }

    testWidgets('after joining by link', (tester) async {
      SharedPreferences.setMockInitialValues({
        'social_unposted_results': jsonEncode([
          {
            'date': _date,
            'outcome': 'win',
            'guessesUsed': 1,
            'par': 3,
            'scoreVsPar': -2,
            'lang': 'en',
          }
        ]),
      });
      await boot(tester, joinCode: 'CODE23', server: _Server(members: []));
      await tester.tap(find.widgetWithText(FilledButton, 'Join group'));
      await pumpUntil(tester, () => find.byType(TextField).evaluate().isNotEmpty, 'the name');
      await tester.enterText(find.byType(TextField).last, 'Me');
      await tester.tap(find.byType(FilledButton).last);
      await expectOwnRow(tester);
    });
  });

  group('leaderboard', () {
    Future<void> open(WidgetTester tester, _Server server) async {
      await tester.pumpWidget(MaterialApp(
        home: GroupLeaderboardScreen(
          group: server._crew,
          date: _date,
          socialService: _service(server),
        ),
      ));
      await tester.pumpAndSettle();
    }

    /// Each row, top to bottom, as "rank|name|line under the name".
    List<String> rows(WidgetTester tester) => [
          for (final tile in tester.widgetList<ListTile>(find.byType(ListTile)))
            [
              ((tile.leading! as CircleAvatar).child! as Text).data,
              (tile.title! as Text).data,
              (tile.subtitle! as Text).data,
            ].join('|'),
        ];

    testWidgets('both languages, ties sharing a rank, a loss, and not played last', (tester) async {
      await open(
        tester,
        _Server(
          members: ['dee', 'cal', 'bo', 'ann', 'eve'],
          results: {
            'cal': _result('cal', 'loss', 10, 'en'),
            'bo': _result('bo', 'win', 3, 'hi-en'),
            'ann': _result('ann', 'win', 3, 'en'),
            'eve': _result('eve', 'win', 5, 'hi-en'),
          },
        ),
      );
      expect(rows(tester), [
        '1|Ann|Won in 3 (par) · English',
        '1|Bo|Won in 3 (par) · Hinglish',
        '3|Eve|Won in 5 (+2 vs par) · Hinglish',
        "4|Cal|Didn't get it · English",
        '–|Dee|Not played yet',
      ]);
      expect(find.byType(SegmentedButton<String>), findsNothing);
    });

    testWidgets('nobody has played: nobody is ranked', (tester) async {
      await open(tester, _Server(members: ['bo', 'ann']));
      expect(rows(tester), ['–|Ann|Not played yet', '–|Bo|Not played yet']);
    });

    test('losses share a rank', () {
      final sorted = rankLeaderboard(
          [_result('bo', 'loss', 10, 'en'), _result('ann', 'loss', 7, 'hi-en')]);
      expect(leaderboardRanks(sorted), [1, 1]);
    });
  });
}
