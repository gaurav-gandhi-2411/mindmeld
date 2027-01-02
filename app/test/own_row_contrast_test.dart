/// The grey line on the player's own, tinted row of a group's board can be read in both themes.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/features/social/group_leaderboard_screen.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/leave_client.dart';

/// WCAG 2.x contrast ratio between [a] and [b].
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}: "Not played yet" on the own row has at least 4.5:1',
        (tester) async {
      SharedPreferences.setMockInitialValues({'social_display_name': 'Me', 'notif_lang': 'en'});
      final client = LeaveClient();
      final service = SocialService(client: client, firebaseInitializer: () async => true);
      await service.ensureSignedIn();
      await tester.pumpWidget(MaterialApp(
        theme: buildWarmerTheme(brightness),
        home: GroupLeaderboardScreen(
          group: const SocialGroup(
            id: 'g1',
            name: 'Crew',
            code: 'CODE23',
            createdBy: 'me',
            memberUids: ['me', 'bo'],
          ),
          date: '2026-12-31',
          socialService: service,
        ),
      ));
      await tester.pumpAndSettle();

      final row = find.widgetWithText(Card, 'Me (you)');
      final line = find.descendant(of: row, matching: find.text('Not played yet'));
      final color = tester
          .widget<RichText>(find.descendant(of: line, matching: find.byType(RichText)))
          .text
          .style!
          .color!;
      final ratio = _contrast(color, tester.widget<Card>(row).color!);
      expect(ratio, greaterThanOrEqualTo(4.5), reason: ratio.toStringAsFixed(2));
    });
  }
}
