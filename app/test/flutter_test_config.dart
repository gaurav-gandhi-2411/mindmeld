import 'dart:async';

import 'package:sqflite/utils/utils.dart' as sqflite;

/// Runs before every test file in this folder (a flutter_test convention).
///
/// sqflite starts a 10 s "database has been locked" warning timer for each query. A widget test that
/// ends while the app still has a query in flight then fails with "A Timer is still pending", which
/// happened at random on busy CI runners. The warning only prints a message, so tests do without it.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // The supported setLockWarningInfo() can only silence the message; the timer would still start.
  // ignore: deprecated_member_use
  sqflite.lockWarningDuration = null;
  await testMain();
}
