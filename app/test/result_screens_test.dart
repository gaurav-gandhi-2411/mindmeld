/// The result screens say only true things: why the round was lost, whether a streak ended, what the
/// bot did (and nothing about it when it is off), and every square of a long round stays on the card.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:mindmeld/main.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _date = '2099-01-01';
const _yesterday = '2098-12-31';

/// "ocean" is the answer, "sea" is rank 2; the bot solves on its second turn.
DailyPayload _payload() {
  const salt = '7ca5996a071e2723';
  final ocean = PayloadCodec.hashWord('ocean', salt);
  final sea = PayloadCodec.hashWord('sea', salt);
  final river = PayloadCodec.hashWord('river', salt);
  const tier = '{"path":[{"rank":50,"band":2},{"rank":1,"band":0}],"solveAt":2}';
  final json = '''{
    "v":3,"lang":"en","date":"$_date",
    "model":"test","n":10000,"salt":"$salt",
    "words":{"$ocean":[1,65535],"$sea":[2,60000],"$river":[3,50000]},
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
  Future<PayloadResult> fetch(String lang, String date) =>
      Future.value(PayloadResult(payload: _fixed, source: PayloadSource.bundledAsset));
}

Guess _guess(int rank) =>
    Guess(word: 'w$rank', rank: rank, similarity: 0.5, band: TemperatureBand.warm);

Future<void> _pumpLoss(
  WidgetTester tester, {
  required int guesses,
  int hintsUsed = 0,
  int? rivalSolveAt,
  bool gaveUp = true,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: LossScreen(
      secret: 'ocean',
      guesses: [for (var i = 0; i < guesses; i++) _guess(100 + i)],
      lang: 'en',
      date: _date,
      hintsUsed: hintsUsed,
      maxGuesses: 10,
      rivalSolveAt: rivalSolveAt,
      gaveUp: gaveUp,
      onClose: () {},
    ),
  ));
  await tester.pump();
}

void main() {
  late Directory tmpDir;
  late String dbPath;
  String? copied;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    copied = null;
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_results_');
    dbPath = p.join(tmpDir.path, 'test.db');
    await AppPersistence.instance.init(dbPath: dbPath);
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  /// Boots the app on a screen tall enough for every button, with the clipboard captured.
  Future<void> boot(WidgetTester tester) async {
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

  Future<void> guess(WidgetTester tester, String word, bool Function() done) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Guess'));
    await tester.pump();
    await pumpUntil(tester, done, 'the guess "$word"');
  }

  Future<void> switchBot(WidgetTester tester) async {
    await tab(tester, 'Settings');
    await tester.tap(find.text('Enable Ember'));
    await pumpUntil(tester, () => true, 'the setting');
    await tester.pump(const Duration(milliseconds: 500));
    await tab(tester, 'Puzzle');
  }

  Future<void> giveUpAfterOneGuess(WidgetTester tester) async {
    await guess(tester, 'sea', () => find.text('Give up').evaluate().isNotEmpty);
    await tester.tap(find.text('Give up'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
    await pumpUntil(tester, () => find.text('Copy & Share').evaluate().isNotEmpty, 'the loss');
  }

  Future<String> share(WidgetTester tester) async {
    await tester.tap(find.text('Copy & Share'));
    await pumpUntil(tester, () => copied != null, 'the copied text');
    return copied!;
  }

  group('why the round was lost', () {
    testWidgets('all guesses used, with the saved loss flag set: Out of guesses', (tester) async {
      await _pumpLoss(tester, guesses: 9, hintsUsed: 1);
      expect(find.textContaining('Out of guesses'), findsOneWidget);
      expect(find.textContaining('You gave up'), findsNothing);
    });

    testWidgets('a real give-up says You gave up', (tester) async {
      await _pumpLoss(tester, guesses: 3, hintsUsed: 1);
      expect(find.textContaining('You gave up'), findsOneWidget);
    });
  });

  group('the bot got there first', () {
    const line = 'Ember got there first this time.';

    testWidgets('not said when the player stopped before its solving turn', (tester) async {
      await _pumpLoss(tester, guesses: 2, rivalSolveAt: 3);
      expect(find.text(line), findsNothing);
    });

    testWidgets('a hint is a turn, as on the board strip', (tester) async {
      await _pumpLoss(tester, guesses: 2, hintsUsed: 1, rivalSolveAt: 3);
      expect(find.text(line), findsOneWidget);
    });

    testWidgets('said when its solving turn was reached', (tester) async {
      await _pumpLoss(tester, guesses: 3, rivalSolveAt: 3);
      expect(find.text(line), findsOneWidget);
    });
  });

  testWidgets('the loss list is named like the win list', (tester) async {
    await _pumpLoss(tester, guesses: 7);
    expect(find.text('Your closest guesses:'), findsOneWidget);
  });

  testWidgets('Settings says who Ember is and uses no other name', (tester) async {
    await boot(tester);
    await tab(tester, 'Settings');
    await tester.scrollUntilVisible(find.text('Enable Ember'), 200,
        scrollable: find.byType(Scrollable).last);
    expect(find.text('Race Ember'), findsOneWidget);
    expect(find.text("Ember is the game's bot. Race it daily."), findsOneWidget);
    for (final old in ['Race the Bot', 'Enable rival', 'AI opponent']) {
      expect(find.textContaining(old), findsNothing);
    }
  });

  group('the bot is called Ember', () {
    final otherName = RegExp(r'\b(bot|rival|opponent)s?\b', caseSensitive: false);

    Iterable<String> otherNames(WidgetTester tester) => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((t) => t.text.toPlainText())
        .where(otherName.hasMatch);

    Future<void> playUntilEmberSolves(WidgetTester tester) async {
      await guess(tester, 'sea', () => find.textContaining('(best #').evaluate().isNotEmpty);
      await guess(tester, 'river', () => find.textContaining('found it').evaluate().isNotEmpty);
      expect(find.textContaining('Ember found it in 2'), findsOneWidget);
      expect(otherNames(tester), isEmpty);
    }

    testWidgets('on the board and the win screen', (tester) async {
      await boot(tester);
      await playUntilEmberSolves(tester);
      await guess(tester, 'ocean', () => find.text('Copy & Share').evaluate().isNotEmpty);
      expect(find.textContaining('Ember won'), findsNWidgets(2));
      expect(otherNames(tester), isEmpty);
    });

    testWidgets('on the loss screen', (tester) async {
      await boot(tester);
      await playUntilEmberSolves(tester);
      await tester.tap(find.text('Give up'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.widgetWithText(TextButton, 'Give up').last);
      await pumpUntil(tester, () => find.text('Copy & Share').evaluate().isNotEmpty, 'the loss');
      expect(find.textContaining('Ember got there first'), findsOneWidget);
      expect(otherNames(tester), isEmpty);
    });

    testWidgets('in Settings, but for the line that says what Ember is', (tester) async {
      await boot(tester);
      await tab(tester, 'Settings');
      expect(otherNames(tester), ["Ember is the game's bot. Race it daily."]);
    });

    // " · " is how the share preview card joins them; the badge above it uses spaces.
    for (final (solveAt, said) in [(1, 'Ember won'), (2, 'Tied Ember'), (3, 'Beat Ember')]) {
      testWidgets('the share preview card says $said', (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: WinScreen(
            secret: 'ocean',
            guesses: [_guess(50), _guess(1)],
            lang: 'en',
            date: _date,
            rivalSolveAt: solveAt,
            onPlayAgain: () {},
          ),
        ));
        await tester.pump();
        expect(find.textContaining('· $said'), findsOneWidget);
      });
    }
  });

  testWidgets('the Hint button looks disabled only when it is', (tester) async {
    Color drawn(String label) => tester
        .widget<RichText>(find.descendant(of: find.text(label), matching: find.byType(RichText)))
        .text
        .style!
        .color!;

    await boot(tester);
    expect(drawn('Hint (1 left)'), WarmerTokens.light.accentText);

    await guess(tester, 'sea', () => find.text('No closer hint').evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(drawn('No closer hint'), WarmerTokens.light.text3);
  });

  group('bot opponent off', () {
    testWidgets('the strip goes and comes back without a reload', (tester) async {
      await boot(tester);
      await guess(tester, 'sea', () => find.textContaining('(best #').evaluate().isNotEmpty);

      await switchBot(tester);
      expect(find.textContaining('Ember'), findsNothing);

      await switchBot(tester);
      expect(find.textContaining('Ember'), findsNWidgets(2)); // the line and the count
    });

    testWidgets('an open win screen and its share text drop it at once', (tester) async {
      await boot(tester);
      await guess(tester, 'sea', () => find.textContaining('(best #').evaluate().isNotEmpty);
      await guess(tester, 'ocean', () => find.text('Copy & Share').evaluate().isNotEmpty);
      expect(find.textContaining('Tied Ember'), findsNWidgets(2)); // badge and card

      await switchBot(tester);
      expect(find.textContaining('Ember'), findsNothing);
      expect(await share(tester), isNot(contains('Ember')));
    });

    for (final won in [true, false]) {
      testWidgets('a ${won ? 'win' : 'loss'} reopened with it off does not mention it',
          (tester) async {
        SharedPreferences.setMockInitialValues({'rival_enabled': false});
        await tester.runAsync(() => AppPersistence.instance.saveDayState(DayState(
              date: _date,
              lang: 'en',
              guesses: [_guess(50), _guess(won ? 1 : 2)],
              hintsUsed: 0,
              won: won,
              gaveUp: !won,
            )));
        await boot(tester);
        expect(find.text('Copy & Share'), findsOneWidget);
        expect(find.textContaining('Ember'), findsNothing);
        expect(await share(tester), isNot(contains('Ember')));
      });
    }
  });

  group('streak reset', () {
    testWidgets('not said to a player with no streak', (tester) async {
      await boot(tester);
      await giveUpAfterOneGuess(tester);
      expect(await share(tester), isNot(contains('streak')));
    });

    testWidgets('said when the loss ends a streak', (tester) async {
      await tester.runAsync(() => AppPersistence.instance
          .recordWin(lang: 'en', guessCount: 3, today: DateTime.parse(_yesterday)));
      await boot(tester);
      await giveUpAfterOneGuess(tester);
      expect(await share(tester), contains('streak reset'));
    });

    for (final (name, lastWin, freeze, ended) in [
      ('won yesterday', '2098-12-31', false, true),
      ('a day missed, no freeze', '2098-12-30', false, false),
      ('a day missed, freeze held', '2098-12-30', true, true),
      ('two days missed, freeze held', '2098-12-29', true, false),
    ]) {
      test('$name: streak ${ended ? 'ended' : 'was already over'}', () async {
        final db = AppPersistence.instance;
        final start = DateTime.parse(lastWin);
        // Seven wins in a row earn one freeze; fewer earn none.
        for (var i = freeze ? 6 : 0; i >= 0; i--) {
          await db.recordWin(
              lang: 'en', guessCount: 3, today: DateTime(start.year, start.month, start.day - i));
        }
        await db.recordLoss(lang: 'en', date: _date);
        expect(await db.streakEndedOn('en', _date), ended);
      });
    }

    test('a later loss with no streak clears the note', () async {
      final db = AppPersistence.instance;
      await db.recordWin(lang: 'en', guessCount: 3, today: DateTime.parse(_yesterday));
      await db.recordLoss(lang: 'en', date: _date);
      await db.recordLoss(lang: 'en', date: _date);
      expect(await db.streakEndedOn('en', _date), isFalse);
    });
  });

  for (final (width, rows) in [(320.0, 2), (360.0, 1)]) {
    testWidgets('15 squares stay inside the result card at $width px, in $rows row(s)', (tester) async {
      tester.view.physicalSize = Size(width, 2000);
      tester.view.devicePixelRatio = 1;
      // The test font is far wider than the real one; shrink text so only the squares are on trial.
      tester.platformDispatcher.textScaleFactorTestValue = 0.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpLoss(tester, guesses: 15, gaveUp: false);

      expect(tester.takeException(), isNull);
      final squares = find.byWidgetPredicate((w) =>
          w is Container && w.constraints == BoxConstraints.tight(const Size(14, 14)));
      expect(squares, findsNWidgets(15));
      for (final element in squares.evaluate()) {
        final box = element.renderObject! as RenderBox;
        expect(box.localToGlobal(Offset(box.size.width, 0)).dx, lessThanOrEqualTo(width - 24));
      }
      final tops = {for (final e in squares.evaluate()) (e.renderObject! as RenderBox).localToGlobal(Offset.zero).dy};
      expect(tops, hasLength(rows));
    });
  }
}
