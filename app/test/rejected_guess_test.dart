/// A turned-away guess is selected with the field still focused, so that the next key typed
/// replaces it. With a screen reader on, where the field loses focus, it is cleared instead.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/onboarding/onboarding_flow.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _date = '2099-01-01';

/// "ocean" is the answer and "sea" is rank 2.
DailyPayload _payload() {
  const salt = '7ca5996a071e2723';
  final json = jsonEncode({
    'v': 1,
    'lang': 'en',
    'date': _date,
    'model': 'test',
    'n': 10000,
    'salt': salt,
    'words': {
      PayloadCodec.hashWord('ocean', salt): [1, 65535],
      PayloadCodec.hashWord('sea', salt): [2, 60000],
    },
    'hints': const <List<dynamic>>[],
    's': 'TbCpaqQ=',
  });
  return PayloadCodec.decode(Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
}

class _FixedClient extends PayloadClient {
  @override
  Future<PayloadResult> fetch(String lang, String date) =>
      Future.value(PayloadResult(payload: _payload(), source: PayloadSource.bundledAsset));

  @override
  Future<PayloadResult> fetchOnboarding(String lang) => fetch(lang, _date);

  @override
  Future<PayloadResult> fetchPack(String packId, int idx, String lang) => fetch(lang, _date);
}

/// Stores nothing, so that no write is still going when a test closes the database.
class _SilentExporter implements AnalyticsExporter {
  @override
  Future<void> logEvent(String name, [Map<String, dynamic>? props]) async {}

  @override
  Future<void> recordError(Object error, StackTrace? stack, {bool fatal = false}) async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> onResume() async {}
}

void main() {
  late Directory tmpDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_rejected_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  TextField field(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField));

  Future<void> pump(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(MaterialApp(home: home));
    await pumpUntilLoaded(tester);
  }

  Widget puzzle({String? packId, bool isPractice = false}) => PuzzleScreen(
        lang: 'en',
        date: _date,
        packId: packId,
        packIdx: packId == null ? null : 1,
        isPractice: isPractice,
        payloadClient: _FixedClient(),
        exporter: _SilentExporter(),
        onWin: () {},
        onLoss: () {},
      );

  /// Types [word] and presses the keyboard's Enter, as on a hardware keyboard.
  Future<void> enter(WidgetTester tester, String word, bool Function() done) async {
    await tester.enterText(find.byType(TextField), word);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await pumpUntil(tester, done, 'the entry "$word"');
  }

  void expectSelected(WidgetTester tester, String text) {
    final controller = field(tester).controller!;
    expect(controller.text, text);
    expect(controller.selection, TextSelection(baseOffset: 0, extentOffset: text.length));
    expect(field(tester).focusNode!.hasFocus, isTrue);
    // What the platform keyboard was told, which is what the next key replaces.
    expect(tester.testTextInput.editingState!['selectionBase'], 0);
    expect(tester.testTextInput.editingState!['selectionExtent'], text.length);
    expect(tester.testTextInput.isVisible, isTrue);
  }

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  testWidgets('an unknown word is selected', semanticsEnabled: false, (tester) async {
    await pump(tester, puzzle());
    await enter(tester, 'xyzzy', () => shows('Not in word list'));
    expectSelected(tester, 'xyzzy');
  });

  for (final (game, packId, isPractice) in [
    ('a pack', 'cricket', false),
    ('an archive', null, true),
  ]) {
    testWidgets('it is selected in $game game too', semanticsEnabled: false, (tester) async {
      await pump(tester, puzzle(packId: packId, isPractice: isPractice));
      await enter(tester, 'xyzzy', () => shows('Not in word list'));
      expectSelected(tester, 'xyzzy');
    });
  }

  testWidgets('a word already guessed is selected', semanticsEnabled: false, (tester) async {
    await pump(tester, puzzle());
    await enter(tester, 'sea', () => field(tester).controller!.text.isEmpty);
    await enter(tester, 'sea', () => shows('Already guessed that word'));
    expectSelected(tester, 'sea');
  });

  testWidgets('spaces only are selected', semanticsEnabled: false, (tester) async {
    await pump(tester, puzzle());
    await enter(tester, '   ', () => true);
    expectSelected(tester, '   ');
  });

  testWidgets('the Guess button selects it too', semanticsEnabled: false, (tester) async {
    await pump(tester, puzzle());
    await tester.enterText(find.byType(TextField), 'xyzzy');
    await tester.tap(find.text('Guess'));
    await tester.pump();
    await pumpUntil(tester, () => shows('Not in word list'), 'the rejection');
    expectSelected(tester, 'xyzzy');
  });

  testWidgets('the tutorial selects it too', semanticsEnabled: false, (tester) async {
    await pump(
      tester,
      OnboardingFlow(
        lang: 'en',
        today: _date,
        payloadClient: _FixedClient(),
        exporter: _SilentExporter(),
        onDone: () {},
      ),
    );
    await enter(tester, 'xyzzy', () => shows('Not in word list'));
    expectSelected(tester, 'xyzzy');
  });

  testWidgets('with a screen reader on, it is cleared', (tester) async {
    await pump(tester, puzzle());
    await enter(tester, 'xyzzy', () => shows('Not in word list'));
    expect(field(tester).controller!.text, isEmpty);
    expect(find.text('Not in word list'), findsOneWidget);
  });
}
