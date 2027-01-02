/// The guess field must always be reachable: small screens, large text, the on-screen keyboard and
/// the bar shown at midnight. Every check uses drags, taps and typing, as a player would, and the
/// app's own font, whose line heights and widths decide what fits.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/day_ready_bar.dart';
import 'package:mindmeld/features/puzzle/guess_tile.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/main.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _first = '2026-06-13';
const _second = '2026-06-14';
const _older = '2026-06-12';
const _keyboard = 260.0;
const _nudge = 'Right idea! Now say it in Hindi.';

const _sizes = [Size(320, 568), Size(360, 640), Size(390, 844)];
const _scales = [1.0, 1.3, 2.0];
const _words = ['wave', 'tide', 'salt', 'fish', 'boat', 'sand', 'rain', 'lake'];

class _Client extends PayloadClient {
  _Client({this.missing});

  /// A day with no puzzle: the day before [_first] stands in for it.
  final String? missing;

  @override
  Future<Set<String>?> publishedDates(String lang, {bool forArchive = false}) async =>
      {_first, _second};

  @override
  Future<PayloadResult> fetchOnboarding(String lang) => fetch(lang, _older);

  @override
  Future<PayloadResult> fetchPack(String packId, int idx, String lang) => fetch(lang, _first);

  @override
  Future<PayloadResult> fetch(String lang, String requested) async {
    final date = requested == missing ? _older : requested;
    const salt = '7ca5996a071e2723';
    String h(String w) => PayloadCodec.hashWord(w, salt);
    final json = jsonEncode({
      'v': 3,
      'lang': lang,
      'date': date,
      'model': 'test',
      'n': 10000,
      'salt': salt,
      'words': {
        h('ocean'): [1, 65535],
        h('sea'): [2, 60000],
        for (final (i, w) in _words.indexed) h(w): [40 + i, 50000 - i],
      },
      'hints': [
        [2, 'sea'],
      ],
      'near': [h('water')],
      's': 'TbCpaqQ=',
      'clue': 'A very large body of salt water that covers most of the planet',
      'maxGuesses': 15,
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

/// The app's font, in place of the test font. Styles that name no family, such as the buttons',
/// still use the test font, whose wider letters leave the field less room than a phone would.
Future<void> _loadRoboto() async {
  final dir = p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', 'cache', 'artifacts',
      'material_fonts');
  final loader = FontLoader('Roboto');
  for (final name in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']) {
    final bytes = File(p.join(dir, name)).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

/// [testWidgetsWithStorage] without a screen reader, which a widget test has on unless told: with
/// one the board drops the field's focus after a guess on purpose.
void phoneTest(String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, semanticsEnabled: false, (tester) async {
    await body(tester);
    await finishStorage(tester);
  });
}

void main() {
  late Directory tmpDir;
  late DateTime now;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await _loadRoboto();
  });

  setUp(() async {
    now = DateTime(2026, 6, 13, 23, 58);
    SharedPreferences.setMockInitialValues({});
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_small_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  final field = find.byType(TextField);
  final guessButton = find.widgetWithText(FilledButton, 'Guess');
  final viewResult = find.widgetWithText(OutlinedButton, 'View result');
  final bar = find.byType(DayReadyBar);
  final play = find.widgetWithText(FilledButton, 'Play');

  /// The guess list, when it scrolls apart from the header.
  final ownList = find.descendant(of: find.byType(PuzzleScreen), matching: find.byType(ListView));

  void size(WidgetTester tester, Size size, double scale, {bool keyboard = false}) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets =
        keyboard ? const FakeViewPadding(bottom: _keyboard) : FakeViewPadding.zero;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  /// The part of the screen the board has: below its title and above the keyboard or the bars.
  Rect board(WidgetTester tester) {
    final view = tester.view.physicalSize;
    final title = find.descendant(of: find.byType(PuzzleScreen), matching: find.byType(AppBar));
    var bottom = view.height - tester.view.viewInsets.bottom;
    for (final below in [bar, find.byType(NavigationBar)]) {
      if (below.evaluate().isNotEmpty) bottom = math.min(bottom, tester.getRect(below).top);
    }
    return Rect.fromLTRB(0, tester.getRect(title).bottom, view.width, bottom);
  }

  bool whole(WidgetTester tester, Finder finder) {
    if (finder.hitTestable().evaluate().isEmpty) return false;
    final rect = tester.getRect(finder);
    final area = board(tester);
    return rect.top >= area.top - 0.5 && rect.bottom <= area.bottom + 0.5;
  }

  /// The field, or just the line typed on where its message makes it taller than the board.
  Finder input(WidgetTester tester) => tester.getSize(field).height <= board(tester).height
      ? field
      : find.byType(EditableText);

  /// Drags the board, as a finger would, until all of [finder] is in view.
  Future<void> reach(WidgetTester tester, Finder finder, String what) async {
    for (var i = 0; i < 40 && !whole(tester, finder); i++) {
      final area = board(tester);
      final rect = finder.evaluate().isEmpty ? null : tester.getRect(finder);
      final below = rect != null && rect.top >= area.top;
      // No further than is still missing, plus the slop a drag spends: a view only a little
      // taller than what is looked for must not be jumped over.
      final missing =
          rect == null ? 50.0 : (below ? rect.bottom - area.bottom : area.top - rect.top);
      final by = missing > 0 ? math.min(50.0, missing + kDragSlopDefault) : 50.0;
      await tester.dragFrom(area.center, Offset(0, below ? -by : by));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(whole(tester, finder), isTrue,
        reason: '$what is out of reach: ${finder.evaluate().isEmpty ? null : tester.getRect(finder)} '
            'in ${board(tester)}');
  }

  void noOverflow(WidgetTester tester, String where) =>
      expect(tester.takeException(), isNull, reason: where);

  /// The bar leaves most of the screen, says all of its message and keeps Play in view.
  Future<void> checkBar(WidgetTester tester, Size view, String where) async {
    if (bar.evaluate().isEmpty || tester.view.viewInsets.bottom > 0) return;
    expect(tester.getSize(bar).height, lessThanOrEqualTo(math.max(view.height * 0.3, 160) + 0.5),
        reason: where);
    if (play.evaluate().isNotEmpty) expect(play.hitTestable(), findsOneWidget, reason: where);
    final message = find.descendant(of: bar, matching: find.textContaining("Today's puzzle"));
    // Only here: with a screen reader on, a guess drops the focus on purpose.
    final semantics = tester.ensureSemantics();
    await tester.pump();
    final node = tester.getSemantics(message);
    expect(node.flagsCollection.isLiveRegion, isTrue, reason: where);
    expect(node.label, tester.widget<Text>(message).data, reason: where);
    semantics.dispose();
    // The end of a long message is a drag away.
    final window = find.ancestor(of: message, matching: find.byType(SingleChildScrollView));
    for (var i = 0;
        i < 20 && tester.getRect(message).bottom > tester.getRect(window).bottom + 0.5;
        i++) {
      await tester.drag(window, const Offset(0, -40));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(tester.getRect(message).bottom, lessThanOrEqualTo(tester.getRect(window).bottom + 0.5),
        reason: where);
  }

  /// Every size and text size, with and without the keyboard: the field and the button can be
  /// brought into view and used, or "View result" once the game is over.
  Future<void> everyScreen(WidgetTester tester, {bool submit = true}) async {
    for (final view in _sizes) {
      for (final scale in _scales) {
        for (final keyboard in [false, true]) {
          final where = '${view.width.toInt()}x${view.height.toInt()} x$scale kb=$keyboard';
          size(tester, view, scale);
          await tester.pump(const Duration(milliseconds: 300));
          noOverflow(tester, where);
          await checkBar(tester, view, where);
          if (field.evaluate().isEmpty) {
            if (keyboard) continue;
            await reach(tester, viewResult, '$where: View result');
            noOverflow(tester, where);
            continue;
          }
          await reach(tester, input(tester), '$where: the field');
          // A message under the field can make it taller than a tiny board: it is read by
          // scrolling.
          if (find.text(_nudge).evaluate().isNotEmpty) {
            await reach(tester, find.text(_nudge), '$where: the nudge');
            await reach(tester, input(tester), '$where: the field');
          }
          await tester.tap(field);
          if (keyboard) {
            size(tester, view, scale, keyboard: true);
            // The line typed on scrolls into view above the keyboard by itself; the rest of a
            // long message is a drag away.
            for (var i = 0; i < 5; i++) {
              await tester.pump(const Duration(milliseconds: 200));
            }
            final line = find.byType(EditableText);
            expect(whole(tester, line), isTrue,
                reason: '$where: typing under the keyboard: ${tester.getRect(line)} '
                    'in ${board(tester)}');
            await reach(tester, input(tester), '$where: the field above the keyboard');
          }
          await tester.enterText(field, 'zzzz');
          await tester.pump(const Duration(milliseconds: 300));
          await reach(tester, guessButton, '$where: Guess');
          if (submit) {
            final before = tester.getTopLeft(field);
            await tester.tap(guessButton);
            await pumpUntilLoaded(tester);
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.text('Not in word list'), findsOneWidget, reason: where);
            expect(tester.getRect(find.text('Not in word list')).bottom,
                lessThanOrEqualTo(board(tester).bottom + 0.5),
                reason: '$where: the message is hidden');
            expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue, reason: where);
            expect(tester.getTopLeft(field).dy, closeTo(before.dy, 0.5), reason: '$where: jumped');
          }
          await tester.enterText(field, '');
          noOverflow(tester, where);
        }
      }
    }
    size(tester, _sizes.last, 1);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> open(
    WidgetTester tester, {
    String lang = 'en',
    String? missing,
    String? shows,
    bool tutorial = false,
  }) async {
    size(tester, const Size(600, 3000), 1);
    await tester.pumpWidget(
      WarmerApp(
        overrides: AppOverrides(
          payloadClient: _Client(missing: missing),
          skipOnboarding: !tutorial,
          lang: lang,
          now: () => now,
        ),
      ),
    );
    final text = shows ?? (tutorial ? 'Learn to play' : 'Guess');
    await pumpUntil(tester, () => find.text(text).evaluate().isNotEmpty, text);
    await pumpUntilLoaded(tester);
  }

  Future<void> guess(WidgetTester tester, String word) async {
    await tester.enterText(field, word);
    await tester.tap(guessButton);
    await tester.pump();
    await pumpUntilLoaded(tester);
  }

  Future<void> midnight(WidgetTester tester) async {
    now = DateTime(2026, 6, 14, 0, 0, 5);
    await tester.pump(const Duration(minutes: 1));
    await pumpUntil(tester, () => bar.evaluate().isNotEmpty, 'the bar');
    await pumpUntilLoaded(tester);
  }

  Future<void> save(
    WidgetTester tester,
    String lang, {
    List<String> words = const ['sea'],
    bool won = false,
  }) =>
      tester.runAsync(
        () => AppPersistence.instance.saveDayState(
          DayState(
            date: _first,
            lang: lang,
            guesses: [
              for (final (i, w) in words.indexed)
                Guess(word: w, rank: 40 + i, similarity: 0.5, band: TemperatureBand.hot),
            ],
            hintsUsed: 0,
            won: won,
            gaveUp: false,
          ),
        ),
      );

  phoneTest('no guesses', (tester) async {
    await open(tester);
    await everyScreen(tester);
  });

  phoneTest('no guesses, bar with Play', (tester) async {
    await open(tester);
    await midnight(tester);
    expect(play, findsOneWidget);
    await everyScreen(tester);
  });

  phoneTest('guesses and a hint', (tester) async {
    await save(tester, 'en', words: _words);
    await open(tester);
    await tester.tap(find.textContaining('Hint ('));
    await pumpUntilLoaded(tester);
    await everyScreen(tester);
  });

  phoneTest('guesses, bar "Finish this one first"', (tester) async {
    await save(tester, 'en', words: _words);
    await open(tester);
    await midnight(tester);
    expect(find.textContaining('Finish this one first'), findsOneWidget);
    await everyScreen(tester);
  });

  phoneTest('a game going in Hinglish, bar with the long sentence', (tester) async {
    await save(tester, 'hi-en');
    await open(tester);
    await midnight(tester);
    expect(find.textContaining('before you tap Play'), findsOneWidget);
    await everyScreen(tester);
  });

  phoneTest('the Hindi nudge under the field, bar "Finish this one first"', (
    tester,
  ) async {
    await save(tester, 'hi-en');
    await open(tester, lang: 'hi-en');
    await midnight(tester);
    await guess(tester, 'water');
    expect(find.text(_nudge), findsOneWidget);
    await everyScreen(tester, submit: false);
  });

  phoneTest('an older puzzle standing in', (tester) async {
    await open(tester, missing: _first);
    expect(find.byKey(const Key('fallback-puzzle-label')), findsOneWidget);
    await everyScreen(tester);
  });

  phoneTest('a finished game with "View result", bar with Play', (tester) async {
    await save(tester, 'en', words: _words, won: true);
    await open(tester, shows: 'Back');
    await tester.tap(find.widgetWithText(TextButton, 'Back'));
    await pumpUntil(tester, () => viewResult.evaluate().isNotEmpty, 'the board');
    await midnight(tester);
    await everyScreen(tester);
  });

  phoneTest('the tutorial', (tester) async {
    await open(tester, tutorial: true);
    expect(field, findsOneWidget);
    await everyScreen(tester);
  });

  for (final (name, practice, packId) in [('practice', true, null), ('a pack', false, 'movies')]) {
    phoneTest(name, (tester) async {
      size(tester, const Size(600, 3000), 1);
      await tester.pumpWidget(
        MaterialApp(
          home: PuzzleScreen(
            lang: 'en',
            date: _first,
            onWin: () {},
            onLoss: () {},
            payloadClient: _Client(),
            isPractice: practice,
            packId: packId,
            packIdx: packId == null ? null : 1,
          ),
        ),
      );
      await pumpUntil(tester, () => field.evaluate().isNotEmpty, 'the puzzle');
      await everyScreen(tester);
    });
  }

  phoneTest('with room, only the list scrolls and the field stays put', (tester) async {
    await save(tester, 'en', words: _words);
    await open(tester);
    size(tester, const Size(390, 844), 1);
    await tester.pump(const Duration(milliseconds: 300));
    expect(ownList, findsOneWidget);
    final top = tester.getTopLeft(field);
    final row = tester.getTopLeft(find.byType(GuessTile).first);
    await tester.drag(ownList, const Offset(0, -200));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getTopLeft(field), top);
    expect(tester.getTopLeft(find.byType(GuessTile).first).dy, lessThan(row.dy));
  });

  phoneTest('without room, one page scrolls and a drag on a row reaches the field', (
    tester,
  ) async {
    await save(tester, 'en', words: _words);
    await open(tester);
    size(tester, const Size(320, 568), 2);
    await tester.pump(const Duration(milliseconds: 300));
    expect(ownList, findsNothing);
    // To the last row, then back to the field, dragging on the rows.
    for (var i = 0; i < 20; i++) {
      await tester.dragFrom(board(tester).center, const Offset(0, -150));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(field.hitTestable(), findsNothing);
    expect(find.byType(GuessTile).hitTestable(), findsWidgets);
    await reach(tester, field, 'the field');
  });

  phoneTest('the field keeps focus and its text as the keyboard takes the room', (
    tester,
  ) async {
    await save(tester, 'en', words: _words);
    await open(tester);
    size(tester, const Size(390, 640), 1);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(field);
    await tester.enterText(field, 'wav');
    final focus = tester.widget<TextField>(field).focusNode!;
    final state = tester.state(find.byType(EditableText));
    for (final keyboard in [true, false]) {
      size(tester, const Size(390, 640), 1, keyboard: keyboard);
      await tester.pump(const Duration(milliseconds: 500));
      expect(focus.hasFocus, isTrue);
      expect(tester.state(find.byType(EditableText)), same(state));
      expect(find.text('wav'), findsOneWidget);
    }
  });
}
