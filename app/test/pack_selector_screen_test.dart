/// Widget tests for [PackSelectorScreen] (phase 6c) using an injected
/// [PackCatalog] pointed at the bundled manifest fixture (no real network).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/packs.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/packs/pack_puzzle_list_screen.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

/// A minimal [AssetBundle] that loads files directly from the file system
/// (relative to app/) — mirrors payload_client_fallback_test.dart's helper.
///
/// Uses a SYNCHRONOUS read (unlike the plain-`test()` fallback helpers
/// elsewhere) because this bundle is exercised from a widget's `initState()`-
/// triggered future chain inside `testWidgets()`; a real `dart:io` async read
/// there never gets scheduled without `tester.runAsync()` wrapping the exact
/// call site, which isn't possible from inside the widget itself.
class _FileSystemAssetBundle extends AssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final file = File(key);
    if (!file.existsSync()) {
      throw Exception('Asset not found: $key');
    }
    final bytes = file.readAsBytesSync();
    return ByteData.view(bytes.buffer);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    throw UnimplementedError();
  }

  @override
  Future<T> loadStructuredData<T>(
    String key,
    Future<T> Function(String value) parser,
  ) {
    throw UnimplementedError();
  }
}

void main() {
  late Directory tmpDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_pack_selector_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Widget buildScreen() {
    // A MockClient that always throws forces the network-first fetch to fail
    // fast and fall through to the injected bundled-asset fixture — avoids
    // relying on flutter_test's implicit HttpClient interception for timing.
    final mockHttp = MockClient((_) async {
      throw const SocketException('Network unreachable');
    });
    final catalog = PackCatalog(
      baseUrl: 'https://unreachable.invalid',
      httpClient: mockHttp,
      assetBundle: _FileSystemAssetBundle(),
    );
    return MaterialApp(home: PackSelectorScreen(lang: 'en', catalog: catalog));
  }

  Future<void> settle(WidgetTester tester) async {
    await pumpUntilLoaded(tester);
  }

  testWidgets('renders all 3 pack tiles, all live, no coming-soon chips',
      (tester) async {
    await tester.pumpWidget(buildScreen());
    await settle(tester);

    expect(find.text('Bollywood'), findsOneWidget);
    expect(find.text('Cricket'), findsOneWidget);
    expect(find.text('Indian Kitchen'), findsOneWidget);

    // All 3 packs are live, so each shows won/count progress.
    expect(find.text('0/25'), findsNWidgets(3));
    expect(find.widgetWithText(Chip, 'Coming soon'), findsNothing);
  });

  testWidgets('a pack that is coming soon does not open when tapped', (tester) async {
    // The shipped manifest has no such pack, so the server sends one.
    final catalog = PackCatalog(
      baseUrl: 'https://example.invalid',
      httpClient: MockClient((_) async => http.Response(
            jsonEncode({
              'v': 1,
              'packs': [
                {
                  'id': 'nature',
                  'title': {'en': 'Nature'},
                  'status': 'coming_soon',
                  'count': 25,
                },
              ],
            }),
            200,
          )),
      assetBundle: _FileSystemAssetBundle(),
    );
    await tester.pumpWidget(MaterialApp(home: PackSelectorScreen(lang: 'en', catalog: catalog)));
    await settle(tester);
    expect(find.widgetWithText(Chip, 'Coming soon'), findsOneWidget);

    await tester.tap(find.text('Nature'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(PackPuzzleListScreen), findsNothing);
  });

  testWidgets('a tile counts the puzzles won in its pack and language', (tester) async {
    await tester.runAsync(() async {
      for (final (idx, lang, won) in [
        (1, 'en', true),
        (2, 'en', true),
        (3, 'en', false), // given up
        (4, 'hi-en', true),
      ]) {
        await AppPersistence.instance.savePackState(PackPuzzleState(
          packId: 'cricket',
          idx: idx,
          lang: lang,
          guesses: const [],
          hintsUsed: 0,
          won: won,
          gaveUp: !won,
        ));
      }
    });
    await tester.pumpWidget(buildScreen());
    await settle(tester);

    final cricket = find.widgetWithText(Card, 'Cricket');
    expect(find.descendant(of: cricket, matching: find.text('2/25')), findsOneWidget);
    expect(find.text('0/25'), findsNWidgets(2));
  });

  testWidgets('tapping the Indian Kitchen tile opens the puzzle list',
      (tester) async {
    await tester.pumpWidget(buildScreen());
    await settle(tester);

    await tester.tap(find.text('Indian Kitchen'));
    await tester.pump(); // begin the route push transition
    await settle(tester); // let PackPuzzleListScreen's sqflite read complete
    await tester.pump(const Duration(milliseconds: 400)); // finish transition

    expect(find.text('Puzzle #1'), findsOneWidget);
  });

  testWidgets('tapping the Bollywood tile opens the puzzle list', (tester) async {
    await tester.pumpWidget(buildScreen());
    await settle(tester);

    await tester.tap(find.text('Bollywood'));
    await tester.pump(); // begin the route push transition
    await settle(tester); // let PackPuzzleListScreen's sqflite read complete
    await tester.pump(const Duration(milliseconds: 400)); // finish transition

    expect(find.text('Puzzle #1'), findsOneWidget);
  });

  testWidgets('tapping the Cricket tile opens the puzzle list', (tester) async {
    await tester.pumpWidget(buildScreen());
    await settle(tester);

    await tester.tap(find.text('Cricket'));
    await tester.pump(); // begin the route push transition
    await settle(tester); // let PackPuzzleListScreen's sqflite read complete
    await tester.pump(const Duration(milliseconds: 400)); // finish transition

    expect(find.text('Puzzle #1'), findsOneWidget);
  });
}
