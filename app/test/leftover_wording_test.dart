/// Wording and small display fixes: Settings, the name dialogs, Stats, the win
/// badge, the packs banner and the `ad_watched` event.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/packs/packs_entry_banner.dart';
import 'package:mindmeld/features/puzzle/guess_tile.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:mindmeld/features/social/display_name_dialog.dart';
import 'package:mindmeld/features/stats/stats_screen.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/stubs/analytics_stub.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

/// Returns a one-hint puzzle without any I/O.
class _HintClient extends PayloadClient {
  @override
  Future<PayloadResult> fetch(String lang, String date) async {
    const salt = '7ca5996a071e2723';
    final json = jsonEncode({
      'v': 1,
      'lang': 'en',
      'date': '2099-01-01',
      'model': 'test',
      'n': 10000,
      'salt': salt,
      'words': {
        PayloadCodec.hashWord('ocean', salt): [1, 65535],
      },
      'hints': [
        [8, 'wave'],
      ],
      's': 'TbCpaqQ=', // "ocean" with this salt
    });
    return PayloadResult(
      payload: PayloadCodec.decode(Uint8List.fromList(gzip.encode(utf8.encode(json)))),
      source: PayloadSource.bundledAsset,
    );
  }
}

/// Opens the name dialog from a button, as the Friends screens do.
Future<void> _openNameDialog(WidgetTester tester, {required int maxLength, String? errorText}) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () => promptDisplayName(context, maxLength: maxLength, errorText: errorText),
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  late Directory tmpDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_wording_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'wording.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  testWidgets('Settings calls the packs "Themed Packs" and names every pack', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(currentLang: 'en', onLangChanged: (_) {}, onReplayOnboarding: () {}),
    ));
    await tester.pump();

    expect(find.textContaining('Puzzle packs'), findsNothing);
    expect(find.text('Themed Packs'), findsNWidgets(2)); // the heading and its row
    expect(find.text('In-App Purchases'), findsNothing);
    final manifest = jsonDecode(
      File('assets/payloads/packs/manifest.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final packs = (manifest['packs'] as List).cast<Map<String, dynamic>>();
    final names = [for (final pack in packs) (pack['title'] as Map)['en'] as String];
    expect(
      find.text('${names.take(names.length - 1).join(', ')} & ${names.last}'),
      findsOneWidget,
    );
  });

  testWidgets('the group name dialog asks for a group name', (tester) async {
    await _openNameDialog(tester, maxLength: kGroupNameMaxLength);

    expect(find.text('Group name'), findsOneWidget);
    expect(find.text('e.g. Family'), findsOneWidget);
    expect(find.text('Display name'), findsNothing);
  });

  testWidgets('the own name dialog uses an example that is not a person', (tester) async {
    await _openNameDialog(tester, maxLength: kDisplayNameMaxLength);

    expect(find.text('Display name'), findsOneWidget);
    expect(find.text('e.g. WordWizard'), findsOneWidget);
  });

  testWidgets('the rejection message may take two lines', (tester) async {
    await _openNameDialog(tester,
        maxLength: kGroupNameMaxLength, errorText: kNameRejectedMessage);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration!.errorMaxLines, 3);
  });

  testWidgets('Stats after only a loss says "No wins yet" and nothing more', (tester) async {
    await tester.runAsync(
        () => AppPersistence.instance.recordLoss(lang: 'en'));
    await tester.pumpWidget(MaterialApp(home: StatsScreen(lang: 'en', today: DateTime.now())));
    await pumpUntilLoaded(tester);

    expect(find.text('No wins yet'), findsOneWidget);
    expect(find.textContaining('play a puzzle'), findsNothing);
  });

  for (final (rivalSolveAt, icon) in [(5, Icons.check), (1, Icons.close)]) {
    testWidgets('the win badge draws ${icon == Icons.check ? 'a tick' : 'a cross'} as an icon',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: WinScreen(
          secret: 'ocean',
          guesses: const [
            Guess(word: 'river', rank: 40, similarity: 0.6, band: TemperatureBand.hot),
            Guess(word: 'ocean', rank: 1, similarity: 1, band: TemperatureBand.scorching),
          ],
          lang: 'en',
          date: '2099-01-01',
          parGuesses: 4,
          rivalSolveAt: rivalSolveAt,
          onPlayAgain: () {},
        ),
      ));
      await tester.pump();

      final badge = find.textContaining('Ember');
      expect(find.descendant(of: badge.first, matching: find.byIcon(icon)), findsOneWidget);
      expect(find.textContaining(RegExp('[✓✗]')), findsNothing);
    });
  }

  testWidgets('the loss title and its moon need no downloaded font', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: LossScreen(
        secret: 'ocean',
        guesses: const [],
        lang: 'en',
        date: '2099-01-01',
        onClose: () {},
      ),
    ));
    await tester.pump();

    final bar = find.byType(AppBar);
    expect(find.descendant(of: bar, matching: find.text('Better luck next time')), findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.byIcon(Icons.nightlight_round)),
      findsOneWidget,
    );
  });

  testWidgets('the packs banner does not say "all live"', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PacksEntryBanner(onTap: () {}, compact: true)),
    ));

    expect(find.text('Bollywood, Cricket & Indian Kitchen'), findsOneWidget);
    expect(find.textContaining('all live'), findsNothing);
  });

  testWidgets('a free hint does not log ad_watched', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: PuzzleScreen(
        lang: 'en',
        date: '2099-01-01',
        onWin: () {},
        onLoss: () {},
        payloadClient: _HintClient(),
      ),
    ));
    await pumpUntilLoaded(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Hint (1 left)'));
    await pumpUntil(tester, () => find.byType(HintTile).evaluate().isNotEmpty, 'the hint');

    final events = await tester.runAsync(AppPersistence.instance.exportAnalyticsBuffer) ?? [];
    final names = [for (final e in events) e['event_name']];
    expect(names, contains(AnalyticsEvent.hintUsed));
    expect(names, isNot(contains(AnalyticsEvent.adWatched)));
  });
}
