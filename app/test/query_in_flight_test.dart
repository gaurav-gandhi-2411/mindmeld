/// A widget test may end while a database query is still running. See flutter_test_config.dart.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory tmpDir;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_in_flight_');
    await AppPersistence.instance.init(dbPath: p.join(tmpDir.path, 'test.db'));
  });

  testWidgets('a query still in flight does not fail the test', (tester) async {
    await tester.pumpWidget(const SizedBox());
    // The second query waits for the first, which cannot finish before the test ends.
    unawaited(AppPersistence.instance.loadDayState('2099-01-01', 'en'));
    unawaited(AppPersistence.instance.loadDayState('2099-01-02', 'en'));
    await tester.pump();
  });
}
