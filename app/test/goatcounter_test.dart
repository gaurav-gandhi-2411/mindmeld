/// What reaches GoatCounter: the mapping from app events, the off switch, and which kinds of play
/// count. The request itself is checked in a browser by firebase-tests/analytics_check.js.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/analytics/goatcounter.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

const _endpoint = 'http://127.0.0.1:9/count';
const _date = '2099-03-01';

class _Inner implements AnalyticsExporter {
  final List<String> names = [];

  @override
  Future<void> logEvent(String name, [Map<String, dynamic>? props]) async =>
      names.add(name);

  @override
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    bool fatal = false,
  }) async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> onResume() async {}
}

class _FixedClient extends PayloadClient {
  static const _salt = '7ca5996a071e2723';

  Future<PayloadResult> _result() async {
    String h(String w) => PayloadCodec.hashWord(w, _salt);
    return PayloadResult(
      payload: DailyPayload.fromJson(
        jsonDecode(
              jsonEncode({
                'v': 3,
                'lang': 'en',
                'date': _date,
                'model': 'test',
                'n': 5000,
                'salt': _salt,
                'words': {
                  h('kitaab'): [1, 65535],
                  h('book'): [2, 60000],
                },
                'hints': <Object>[],
                's': 'TbCpaqQ=',
                'maxGuesses': 15,
              }),
            )
            as Map<String, dynamic>,
      ),
      source: PayloadSource.bundledAsset,
    );
  }

  @override
  Future<PayloadResult> fetch(String lang, String date) => _result();

  @override
  Future<PayloadResult> fetchPack(String packId, int idx, String lang) =>
      _result();

  @override
  Future<PayloadResult> fetchOnboarding(String lang) => _result();
}

void main() {
  late List<Uri> sent;
  late GoatCounter counter;
  List<String> paths() => sent.map((u) => u.queryParameters['p']!).toList();

  setUp(() {
    sent = [];
    counter = GoatCounter(endpoint: _endpoint, send: sent.add);
  });

  test('a site code or a local URL switches it on; anything else is off', () {
    expect(
      goatCounterEndpoint('warmer-game'),
      'https://warmer-game.goatcounter.com/count',
    );
    expect(goatCounterEndpoint(_endpoint), _endpoint);
    expect(
      goatCounterEndpoint('http://localhost:8/count'),
      'http://localhost:8/count',
    );
    for (final bad in [
      '',
      ' ',
      'Warmer',
      'a.b',
      'a/b',
      'a_b',
      'https://evil.test/count',
      'x?y',
    ]) {
      expect(goatCounterEndpoint(bad), isNull, reason: '"$bad"');
    }
  });

  test(
    'a default build is off: nothing is sent and the exporter is not wrapped',
    () {
      expect(goatCounterEndpoint(AppConfig.goatCounterCode), isNull);
      final off = GoatCounter(
        endpoint: goatCounterEndpoint(''),
        send: sent.add,
      );
      final inner = _Inner();
      expect(off.wrap(inner), same(inner));
      off.visit('en');
      off.track('share_tapped', {'lang': 'en'});
      expect(sent, isEmpty);
    },
  );

  test('all eight events map to their paths', () {
    counter.visit('en');
    counter.track('guess_made', {
      'lang': 'en',
      'mode': 'daily',
      'guess_number': 1,
    });
    counter.track('graduated_to_daily', {'lang': 'en', 'from': 'loss'});
    counter.track('win', {'lang': 'en', 'guesses_used': 5});
    counter.track('loss', {'lang': 'hi-en', 'guesses_used': 15});
    counter.track('share_tapped', {'lang': 'en'});
    counter.track('nudge_shown', {'lang': 'hi-en'});
    counter.track('not_in_word_list', {'lang': 'en'});
    expect(paths(), [
      'visit/en',
      'first-guess/en',
      'daily-started/en',
      'tutorial-finished/en',
      'daily-finished/en/win/5',
      'daily-finished/hi-en/loss/15',
      'share/en',
      'nudge/hi-en',
      'not-in-list/en',
    ]);
    expect(sent.first.queryParameters.keys, unorderedEquals(['p', 't', 'rnd']));
    // Counted once per visitor, like the visit, so without 'ns'.
    expect(sent[1].queryParameters.keys, unorderedEquals(['p', 't', 'e', 'rnd']));
    for (final url in sent.skip(2)) {
      expect(
        url.queryParameters.keys,
        unorderedEquals(['p', 't', 'e', 'ns', 'rnd']),
      );
      expect(url.queryParameters['e'], 'true');
      expect(url.queryParameters['ns'], '1');
    }
  });

  test(
    'once-only events are sent once; share, nudge and not-in-list every time',
    () {
      counter.visit('en');
      counter.visit('hi-en');
      for (var i = 1; i <= 2; i++) {
        counter.track('guess_made', {
          'lang': 'en',
          'mode': 'tutorial',
          'guess_number': i,
        });
        counter.track('guess_made', {
          'lang': 'hi-en',
          'mode': 'daily',
          'guess_number': i + 1,
        });
        counter.track('graduated_to_daily', {'lang': 'en'});
        counter.track('share_tapped', {'lang': 'en'});
        counter.track('nudge_shown', {'lang': 'hi-en'});
        counter.track('not_in_word_list', {'lang': 'en'});
      }
      expect(paths(), [
        'visit/en',
        'first-guess/en',
        'tutorial-finished/en',
        'share/en',
        'nudge/hi-en',
        'not-in-list/en',
        'share/en',
        'nudge/hi-en',
        'not-in-list/en',
      ]);
    },
  );

  test(
    'other properties never reach the request; unknown languages and events send nothing',
    () {
      const hostile = {
        'word': 'zebraword',
        'day': _date,
        'date': _date,
        'group_code': 'GRPCODE',
        'rank': 4321,
      };
      for (final name in [
        'share_tapped',
        'nudge_shown',
        'not_in_word_list',
        'graduated_to_daily',
      ]) {
        counter.track(name, {'lang': 'en', ...hostile});
      }
      counter.track('guess_made', {
        'lang': 'en',
        'mode': 'daily',
        'guess_number': 1,
        ...hostile,
      });
      counter.track('win', {'lang': 'en', 'guesses_used': 3, ...hostile});
      counter.track('loss', {
        'lang': 'en',
        'guesses_used': 'zebraword',
        ...hostile,
      });
      expect(sent, hasLength(7));
      for (final secret in ['zebraword', _date, 'GRPCODE', '4321']) {
        expect(
          sent.map((u) => '$u'.replaceAll(RegExp(r'rnd=\d+'), '')).join(),
          isNot(contains(secret)),
        );
      }

      sent.clear();
      counter.visit('fr');
      counter.track('share_tapped', {'lang': 'zebraword'});
      counter.track('share_tapped');
      counter.track('hint_used', {'lang': 'en'});
      expect(sent, isEmpty);
    },
  );

  group('which play counts', () {
    late Directory tmpDir;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      AppPersistence.resetForTest();
      tmpDir = await Directory.systemTemp.createTemp('mindmeld_goatcounter_');
      await AppPersistence.instance.init(
        dbPath: p.join(tmpDir.path, 'test.db'),
      );
    });

    tearDown(() async {
      await AppPersistence.instance.close();
      AppPersistence.resetForTest();
      await tmpDir.delete(recursive: true);
    });

    /// Opens a puzzle of one kind, types an unranked guess and then the answer.
    Future<void> play(
      WidgetTester tester, {
      bool practice = false,
      bool onboarding = false,
      String? packId,
    }) async {
      var won = false;
      await tester.pumpWidget(
        MaterialApp(
          home: PuzzleScreen(
            lang: 'en',
            date: _date,
            isPractice: practice,
            isOnboarding: onboarding,
            packId: packId,
            packIdx: packId == null ? null : 1,
            onWin: () => won = true,
            onLoss: () {},
            onSkip: onboarding ? () {} : null,
            payloadClient: _FixedClient(),
            exporter: counter.wrap(_Inner()),
          ),
        ),
      );
      await pumpUntil(
        tester,
        () => find.byType(TextField).evaluate().isNotEmpty,
        'the puzzle',
      );
      final field = find.byType(TextField);
      for (final (word, done) in [
        // The field is cleared once a guess has been counted.
        (
          'book',
          () => tester.widget<TextField>(field).controller!.text.isEmpty,
        ),
        ('kitaab', () => won),
      ]) {
        await tester.enterText(field, word);
        await tester.tap(find.text('Guess'));
        await tester.pump();
        await pumpUntil(tester, done, 'the guess "$word" to be handled');
      }
    }

    testWidgets("today's puzzle counts", (tester) async {
      await play(tester);
      expect(paths(), [
        'first-guess/en',
        'daily-started/en',
        'daily-finished/en/win/2',
      ]);
    });

    testWidgets('the tutorial counts a first guess and no daily events', (
      tester,
    ) async {
      await play(tester, onboarding: true, packId: 'onboarding');
      expect(paths(), ['first-guess/en']);
    });

    testWidgets('practice and archive send nothing', (tester) async {
      await play(tester, practice: true);
      expect(sent, isEmpty);
    });

    testWidgets('packs send nothing', (tester) async {
      await play(tester, packId: 'animals');
      expect(sent, isEmpty);
    });
  });
}
