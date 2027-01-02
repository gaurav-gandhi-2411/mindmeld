import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/persistence.dart';

/// Alternates real time (database writes) and fake time (the app's timers) until [done] holds.
///
/// Fixed waits made these tests flaky: when a write took longer than the wait on a busy CI runner,
/// the win or loss timer was created after the last pump and never fired. Fails after about 10 s.
Future<void> pumpUntil(WidgetTester tester, bool Function() done, String what) async {
  for (var i = 0; i < 200; i++) {
    if (done()) {
      await tester.pump();
      return;
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 200));
  }
  fail('timed out waiting for $what');
}

/// Lets the app's storage work finish. Much of it shows no spinner, so the screen cannot say when it
/// is done. The database answers in order: a read of our own returns only after the app's earlier
/// calls, however slow, and pumping then lets the app make its next one. Twelve turns are more than
/// the longest chain of calls. No fake time passes.
Future<void> finishStorage(WidgetTester tester) async {
  if (AppPersistence.instance.activeBackendKind == null) return;
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(AppPersistence.instance.exportAnalyticsBuffer);
    await tester.pump();
  }
}

/// [testWidgets] for a test with a database: storage is left idle, because tearDown closes it.
void testWidgetsWithStorage(String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (tester) async {
    await body(tester);
    await finishStorage(tester);
  });
}

/// Waits until storage is idle and the visible screen shows no loading spinner on two checks in a
/// row. Hidden tabs are ignored: without Firebase the Friends tab spins forever.
Future<void> pumpUntilLoaded(WidgetTester tester) async {
  await finishStorage(tester);
  var idle = 0;
  await pumpUntil(tester, () {
    final loading = find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    idle = loading ? 0 : idle + 1;
    return idle >= 2;
  }, 'loading to finish');
  await finishStorage(tester);
}

/// Waits until the event [name] is stored. The app shows its message first and stores the event
/// after; a test that ends in between closes the database under that write.
Future<void> waitForEvent(WidgetTester tester, String name) async {
  for (var i = 0; i < 200; i++) {
    final stored = await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final events = await AppPersistence.instance.exportAnalyticsBuffer();
      if (!events.any((e) => e['event_name'] == name)) return false;
      // Storing an event ends with a clean-up query. This one queues behind it.
      await AppPersistence.instance.exportAnalyticsBuffer();
      return true;
    });
    await tester.pump();
    if (stored!) return;
  }
  fail('the event $name was never stored');
}
