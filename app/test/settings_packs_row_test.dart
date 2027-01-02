/// The "Themed Packs" row in Settings: shown, enabled, and opening the pack list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:mindmeld/notifications/notification_service.dart';
import 'package:mindmeld/social/social_service.dart';

/// `firebaseInitializer: () async => false` keeps Settings from starting a real Firebase.
Widget _buildSettings() {
  return MaterialApp(
    home: SettingsScreen(
      currentLang: 'en',
      onLangChanged: (_) {},
      onReplayOnboarding: () {},
      notificationService: NotificationService(
        socialService: SocialService(firebaseInitializer: () async => false),
      ),
    ),
  );
}

void main() {
  testWidgets('the Themed Packs row is enabled and opens the pack list', (tester) async {
    await tester.pumpWidget(_buildSettings());
    await tester.pump();

    // The section heading carries the same name, so the row is looked for as a row.
    final row = find.widgetWithText(ListTile, 'Themed Packs');
    expect(row, findsOneWidget);
    expect(tester.widget<ListTile>(row).enabled, isTrue);
    expect(find.byType(PackSelectorScreen), findsNothing);

    await tester.tap(row);
    await tester.pump();
    await tester.pump(); // let the pushed route's first frame build

    expect(find.byType(PackSelectorScreen), findsOneWidget);
  });
}
