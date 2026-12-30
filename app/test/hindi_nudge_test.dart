/// In Hinglish, typing the answer's exact English name asks for the Hindi word instead of giving a
/// rank. It costs no guess. The two events carry the language only, never what was typed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/guess_tile.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _nudge = 'Right idea! Now say it in Hindi.';
const _date = '2099-03-01';

class _FakeExporter implements AnalyticsExporter {
  final List<(String, Map<String, dynamic>?)> events = [];

  @override
  Future<void> logEvent(String name, [Map<String, dynamic>? props]) async =>
      events.add((name, props));

  @override
  Future<void> recordError(Object error, StackTrace? stack, {bool fatal = false}) async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> onResume() async {}
}

class _FixedClient extends PayloadClient {
  _FixedClient(this._payload);
  final DailyPayload _payload;

  @override
  Future<PayloadResult> fetch(String lang, String date) =>
      Future.value(PayloadResult(payload: _payload, source: PayloadSource.bundledAsset));
}

/// "kitaab" wins and "book" is rank 2; "tome" is not in the word list at all.
DailyPayload _payload(List<String>? near) {
  const salt = '7ca5996a071e2723';
  String h(String w) => PayloadCodec.hashWord(w, salt);
  return DailyPayload.fromJson(jsonDecode(jsonEncode({
    'v': 3,
    'lang': 'hi-en',
    'date': _date,
    'model': 'test',
    'n': 5000,
    'salt': salt,
    'words': {
      h('kitaab'): [1, 65535],
      h('book'): [2, 60000],
      h('kalam'): [3, 50000],
    },
    'hints': <Object>[],
    's': 'TbCpaqQ=',
    'maxGuesses': 15,
    if (near != null) 'near': near.map(h).toList(),
  })) as Map<String, dynamic>);
}

void main() {
  late Directory tmpDir;
  late _FakeExporter exporter;
  late bool won;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_nudge_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
    exporter = _FakeExporter();
    won = false;
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> open(WidgetTester tester, List<String>? near) async {
    await tester.pumpWidget(MaterialApp(
      home: PuzzleScreen(
        lang: 'hi-en',
        date: _date,
        onWin: () => won = true,
        onLoss: () {},
        payloadClient: _FixedClient(_payload(near)),
        exporter: exporter,
      ),
    ));
    await pumpUntil(tester, () => find.byType(TextField).evaluate().isNotEmpty, 'the puzzle');
  }

  Future<void> guess(WidgetTester tester, String word, bool Function() until) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Guess'));
    await tester.pump();
    await pumpUntil(tester, until, 'the guess "$word" to be handled');
  }

  bool shown(String text) => find.text(text).evaluate().isNotEmpty;
  Future<int> saved(WidgetTester tester) async =>
      (await tester.runAsync(() => AppPersistence.instance.loadDayState(_date, 'hi-en')))
          ?.guesses
          .length ??
      0;
  Iterable<Map<String, dynamic>?> events(String name) =>
      exporter.events.where((e) => e.$1 == name).map((e) => e.$2);

  testWidgets('an English name gets the nudge, ranked or not, and costs no guess', (tester) async {
    await open(tester, ['book', 'tome']);
    for (final word in ['book', 'Tome ']) {
      await guess(tester, word, () => shown(_nudge));
      expect(find.text('Not in word list'), findsNothing);
      expect(find.byType(GuessTile), findsNothing);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    }
    expect(await saved(tester), 0);
    expect(events('nudge_shown'), [
      {'lang': 'hi-en'},
      {'lang': 'hi-en'},
    ]);
    expect(events('guess_made'), isEmpty);
  });

  testWidgets('the next guess clears the nudge', (tester) async {
    await open(tester, ['book']);
    await guess(tester, 'book', () => shown(_nudge));
    await guess(tester, 'kalam', () => find.byType(GuessTile).evaluate().isNotEmpty);
    expect(find.text(_nudge), findsNothing);
    expect(await saved(tester), 1);
  });

  testWidgets('a word that wins is never turned away', (tester) async {
    await open(tester, ['kitaab']);
    await guess(tester, 'kitaab', () => won);
    expect(events('nudge_shown'), isEmpty);
  });

  testWidgets('an unknown word is counted without the word itself', (tester) async {
    await open(tester, ['book']);
    await guess(tester, 'xyzquux', () => shown('Not in word list'));
    expect(find.text(_nudge), findsNothing);
    expect(events('not_in_word_list'), [
      {'lang': 'hi-en'},
    ]);
    expect(exporter.events.toString(), isNot(contains('xyzquux')));
  });

  testWidgets('a puzzle without the list ranks the English word as before', (tester) async {
    await open(tester, null);
    await guess(tester, 'book', () => find.byType(GuessTile).evaluate().isNotEmpty);
    expect(find.text(_nudge), findsNothing);
    expect(await saved(tester), 1);
  });
}
