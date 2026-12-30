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

/// Waits until the visible screen shows no loading spinner on two checks in a row. Hidden tabs are
/// ignored: without Firebase the Friends tab spins forever.
Future<void> pumpUntilLoaded(WidgetTester tester) {
  var idle = 0;
  return pumpUntil(tester, () {
    final loading = find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    idle = loading ? 0 : idle + 1;
    return idle >= 2;
  }, 'loading to finish');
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
