/// The tutorial's colour legend shows the squares the share text uses.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/features/onboarding/onboarding_screen.dart';

void main() {
  testWidgets('each band row has the square the share text uses', (tester) async {
    await tester.pumpWidget(MaterialApp(home: OnboardingScreen(onDone: () {})));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }

    for (final band in TemperatureBand.values.where((b) => b != TemperatureBand.win)) {
      expect(find.textContaining('${band.emoji} ${band.label} — '), findsOneWidget);
    }
    expect(find.textContaining('(same blue square)'), findsOneWidget);
    expect(find.textContaining('🟩'), findsNothing);
  });
}
