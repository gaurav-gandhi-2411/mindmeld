/// Older puzzles are named as what they are: one standing in for a missing day is never called
/// today's, a finished day reopened from the archive is not called practice, and days kept out of
/// the archive are never offered.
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
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _today = '2026-12-31';
const _older = '2026-12-30';
const _olderNumber = 202;
const _sentence = "Today's puzzle isn't ready yet. This is the one from Dec 30.";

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
  final String? served;
  Set<String>? published;

  @override
  Future<PayloadResult> fetch(String lang, String date) async => PayloadResult(
        payload: _payload(served ?? date),
        source: PayloadSource.network,
        servedDate: served ?? date,
        requestedDate: date,
      );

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
    SharedPreferences.setMockInitialValues({});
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
      pumpUntil(tester, () => finder.evaluate().isNotEmpty, '$finder');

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

  WarmerApp app(PayloadClient client) => WarmerApp(
        overrides: AppOverrides(
          payloadClient: client,
          skipOnboarding: true,
          fixedDate: _today,
        ),
      );

  final anyToday = find.textContaining(RegExp('today', caseSensitive: false));

  for (final won in [true, false]) {
    testWidgets('a stand-in puzzle is named by its own date on the board and the '
        '${won ? 'win' : 'loss'}', (tester) async {
      await pump(tester, app(_Client(served: _older)));
      await waitFor(tester, find.text('Salt water'));

      expect(find.text(_sentence), findsOneWidget);
      expect(find.textContaining('Dec 30, 2026'), findsOneWidget);
      expect(find.textContaining('Dec 31'), findsNothing);
      expect(find.text('CLUE'), findsOneWidget);
      expect(anyToday, findsOneWidget, reason: 'only the sentence that says it is not ready');

      await guess(tester, 'sea', find.text('Give up'));
      if (won) {
        await guess(tester, 'ocean', find.widgetWithText(AppBar, 'You got it!'));
      } else {
        await tester.tap(find.text('Give up'));
        await pumpUntilLoaded(tester);
        await tap(tester, find.widgetWithText(TextButton, 'Give up').last,
            find.textContaining('Better luck next time'));
      }

      expect(find.textContaining('Puzzle #$_olderNumber'), findsOneWidget);
      expect(find.textContaining('#${_olderNumber + 1}'), findsNothing);
      expect(anyToday, findsNothing);
      final text = await share(tester);
      expect(text, startsWith('Warmer #$_olderNumber (English)'));
      expect(text.toLowerCase(), isNot(contains('today')));
    });
  }

  testWidgets('a stand-in puzzle with every hint shown does not speak of today', (tester) async {
    await tester.runAsync(() => AppPersistence.instance.saveDayState(DayState(
          date: _today,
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

  testWidgets("today's own puzzle is worded as before", (tester) async {
    await pump(tester, app(_Client()));
    await waitFor(tester, find.text('Salt water'));

    expect(find.textContaining('Dec 31, 2026'), findsOneWidget);
    expect(find.text("TODAY'S CLUE"), findsOneWidget);
    expect(find.byKey(const Key('fallback-puzzle-label')), findsNothing);
    await guess(tester, 'ocean', find.widgetWithText(AppBar, 'You got it!'));
    expect(find.textContaining('Puzzle #${_olderNumber + 1}'), findsOneWidget);
  });

  testWidgets('a daily finished on its day is not called practice when reopened', (tester) async {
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

  testWidgets('a past day played from the archive is called practice', (tester) async {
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

  testWidgets('a list that cannot be read shows no days; Retry shows them', (tester) async {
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
