/// The page's loading screen (web/index.html) goes away on the ready signal, so the signal must
/// not be sent while the puzzle still shows a spinner, and must be sent once, also on an error.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/core/ready_signal.dart';
import 'package:mindmeld/features/puzzle/puzzle_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/pump_until.dart';

/// Keeps the load in flight until the test ends it with an error.
class _HeldClient extends PayloadClient {
  final Completer<PayloadResult> answer = Completer<PayloadResult>();

  @override
  Future<PayloadResult> fetch(String lang, String date) => answer.future;
}

Widget _screen(PayloadClient client) => MaterialApp(
      key: UniqueKey(),
      home: PuzzleScreen(
        lang: 'en',
        date: '2099-01-01',
        onWin: () {},
        onLoss: () {},
        payloadClient: client,
      ),
    );

void main() {
  late Directory tmpDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_ready_signal_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
    resetAppReady();
  });

  tearDown(() async {
    resetAppReady();
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  testWidgets('sent once, and not while the puzzle is loading', (tester) async {
    var sent = 0;
    appReadySink = () => sent++;

    final client = _HeldClient();
    await tester.pumpWidget(_screen(client));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(sent, 0);

    client.answer.completeError(Exception('offline'));
    await pumpUntilLoaded(tester);
    expect(find.textContaining('Failed to load puzzle'), findsOneWidget);
    expect(sent, 1);

    // A later screen (retry, another tab, a new puzzle) does not send it again.
    final second = _HeldClient();
    await tester.pumpWidget(_screen(second));
    second.answer.completeError(Exception('offline'));
    await pumpUntilLoaded(tester);
    expect(sent, 1);
  });
}
