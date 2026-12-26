import 'package:flutter_test/flutter_test.dart';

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
