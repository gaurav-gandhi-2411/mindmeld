// The app's part of sending a result on joining: which day it passes, and a join that finishes
// after the player has backed out of the invite.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/main.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/group_server.dart';
import 'support/join_service.dart';
import 'support/pump_until.dart';

class _Payloads extends PayloadClient {
  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async => {};

  @override
  Future<PayloadResult> fetch(String lang, String date) async {
    const salt = '7ca5996a071e2723';
    final json = jsonEncode({
      'v': 3, // the version with a par, which the result screen needs to queue anything
      'lang': lang,
      'date': date,
      'model': 'test',
      'n': 10000,
      'salt': salt,
      'words': {
        PayloadCodec.hashWord('ocean', salt): [1, 65535],
      },
      'hints': const <List<dynamic>>[],
      's': 'TbCpaqQ=',
      'parGuesses': 4,
    });
    return PayloadResult(
      payload: PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json)))),
      source: PayloadSource.bundledAsset,
    );
  }
}

/// Notes the day each join and creation is given.
class _Recorder extends JoinService {
  _Recorder() : super(name: 'Asha');

  final days = <String?>[];
  int sends = 0;

  @override
  Future<void> sendWaiting() async => sends++;

  @override
  bool get hasLocalIdentity => true;

  @override
  Future<List<SocialGroup>> myGroups() async => [];

  @override
  Future<JoinCodeResult> joinByCode({
    required String code,
    required String displayName,
    required String? Function() today,
  }) async {
    days.add(today());
    return const JoinCodeResult(status: JoinCodeStatus.offline);
  }

  @override
  Future<CreateGroupResult> createGroup({
    required String groupName,
    required String displayName,
    required String? Function() today,
  }) async {
    days.add(today());
    return const CreateGroupResult(status: CreateGroupStatus.offline);
  }
}

void main() {
  late Directory tmpDir;
  late DateTime now;

  DateTime noon(String day) => DateTime.parse('$day 12:00:00');

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_result_join_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> boot(WidgetTester tester, SocialService service, {String? joinCode}) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(WarmerApp(
      overrides: AppOverrides(
        payloadClient: _Payloads(),
        skipOnboarding: true,
        lang: 'en',
        now: () => now,
        buildDate: '2027-01-02',
        joinCode: joinCode,
        socialService: service,
      ),
    ));
    await pumpUntilLoaded(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Finder tabNamed(String label) =>
      find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

  // The clock moves on after the screen was built: the day asked at the tap is what counts.
  for (final (later, sent) in [
    ('2027-01-03', '2027-01-03'),
    ('2026-01-01', null), // a wrong date
  ]) {
    testWidgetsWithStorage('joining from a link passes $sent when the clock then says $later', (tester) async {
      now = noon('2027-01-02');
      final service = _Recorder();
      await boot(tester, service, joinCode: 'ABC234');
      now = noon(later);
      await tap(tester, find.widgetWithText(FilledButton, 'Join group'));
      expect(service.days, [sent]);
    });

    testWidgetsWithStorage('creating and joining from Friends pass $sent when the clock says $later',
        (tester) async {
      now = noon('2027-01-02');
      SharedPreferences.setMockInitialValues({'social_display_name': 'Asha'});
      final service = _Recorder();
      await boot(tester, service);
      await tap(tester, tabNamed('Friends'));
      now = noon(later);

      await tap(tester, find.text('Create a group'));
      await tester.enterText(find.byType(TextField).last, 'Cousins');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntilLoaded(tester);
      await tap(tester, find.text('Join a group'));
      await tester.enterText(find.byType(TextField).last, 'ABC234');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntilLoaded(tester);

      expect(service.days, [sent, sent]);
    });
  }

  // A result is queued when its game is finished, and by nothing that only shows it.
  for (final how in ['"View result"', 'a language switch', 'a reload']) {
    testWidgetsWithStorage('opening a result already finished by $how queues nothing', (
      tester,
    ) async {
        now = noon('2027-01-02');
        await tester.runAsync(
          () => AppPersistence.instance.saveDayState(
            const DayState(
              date: '2027-01-02',
              lang: 'en',
              guesses: [Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win)],
              hintsUsed: 0,
              won: true,
              gaveUp: false,
            ),
          ),
        );
        // Saved with nothing queued, as for one who first used Friends after the game.
        SharedPreferences.setMockInitialValues({'social_display_name': 'Asha'});
        await boot(tester, _Recorder());
        final result = find.widgetWithText(AppBar, 'You got it!');
        expect(result, findsOneWidget);
        // Midnight passes with the app in front: yesterday's result is still to hand.
        now = noon('2027-01-03');
        if (how == '"View result"') {
          await tap(tester, find.widgetWithText(TextButton, 'Back'));
          await pumpUntilLoaded(tester);
          await tap(tester, find.widgetWithText(OutlinedButton, 'View result'));
        } else if (how == 'a language switch') {
          await tap(tester, tabNamed('Settings'));
          await tap(tester, find.text('Hinglish'));
          await tap(tester, find.text('English'));
          await tap(tester, tabNamed('Puzzle'));
        }
        await pumpUntilLoaded(tester);
        expect(result, findsOneWidget);
        expect(await tester.runAsync(UnpostedResults.load), isEmpty);
        expect(await tester.runAsync(UnpostedResults.today), isNull);
        await tester.pump(const Duration(seconds: 30)); // a Firebase load given up on
    });
  }

  for (final won in [true, false]) {
    testWidgetsWithStorage('the ${won ? 'win' : 'loss'} screen sends what waits', (tester) async {
      now = noon('2027-01-02');
      await tester.runAsync(
        () => AppPersistence.instance.saveDayState(
          DayState(
            date: '2027-01-02',
            lang: 'en',
            guesses: const [
              Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.win),
            ],
            hintsUsed: 0,
            won: won,
            gaveUp: !won,
          ),
        ),
      );
      final service = _Recorder();
      await boot(tester, service);
      expect(
        won
            ? find.widgetWithText(AppBar, 'You got it!')
            : find.textContaining('Better luck next time'),
        findsOneWidget,
      );
      expect(service.sends, 1);
    });
  }

  testWidgetsWithStorage('a join finishing after back shows nothing, sends the result, and lists the group',
      (tester) async {
    now = noon('2027-01-02');
    SharedPreferences.setMockInitialValues({
      'social_display_name': 'Asha',
      'social_today_result': jsonEncode({
        'date': '2027-01-02',
        'outcome': 'win',
        'guessesUsed': 3,
        'par': 4,
        'scoreVsPar': -1,
        'lang': 'en',
      }),
    });
    final server = GroupServer();
    final client = GroupClient(server)..slowJoin = Completer<void>();
    final service = SocialService(client: client, firebaseInitializer: () async => true);
    await boot(tester, service, joinCode: 'G1');
    await tap(tester, find.widgetWithText(FilledButton, 'Join group'));

    await tester.binding.handlePopRoute();
    await pumpUntilLoaded(tester);
    expect(find.byType(NavigationBar), findsOneWidget);

    client.slowJoin!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsNothing);
    expect(server.posted, {'g1/2027-01-02'});

    await tap(tester, tabNamed('Friends'));
    await pumpUntilLoaded(tester);
    expect(find.widgetWithText(ListTile, 'g1'), findsOneWidget);
  });
}
