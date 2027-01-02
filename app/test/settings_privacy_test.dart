/// Widget tests for the "Privacy policy" tile in [SettingsScreen]: it is shown, and tapping it
/// opens a dialog with the policy URL as [SelectableText].
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:mindmeld/notifications/notification_service.dart';
import 'package:mindmeld/social/social_service.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Wraps [SettingsScreen] in a [MaterialApp] so dialogs have a valid overlay.
///
/// `firebaseInitializer: () async => false` keeps the Notifications section
/// (6b) from attempting a real `Firebase.initializeApp()` on the test VM —
/// that would otherwise hang until a 20s timeout and fail the test on a dangling Timer.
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

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  // -------------------------------------------------------------------------
  // "Privacy policy" must ALWAYS render
  // -------------------------------------------------------------------------

  group('"Privacy policy" tile — always visible', () {
    testWidgets(
      '"Privacy policy" ListTile is present',
      (tester) async {
        await tester.pumpWidget(_buildSettings());
        await tester.pump();

        expect(
          find.text('Privacy policy'),
          findsOneWidget,
          reason: '"Privacy policy" tile must always be visible',
        );
      },
    );

    testWidgets(
      'tapping "Privacy policy" opens an AlertDialog',
      (tester) async {
        await tester.pumpWidget(_buildSettings());
        await tester.pump();

        // Scroll the tile into view before tapping — the list is taller than
        // the 800x600 test viewport, so the privacy tiles may be off-screen.
        // ensureVisible scrolls until the widget is fully within the viewport.
        await tester.ensureVisible(find.text('Privacy policy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Privacy policy'));
        await tester.pumpAndSettle();

        // The dialog must appear.
        expect(find.byType(AlertDialog), findsOneWidget);
      },
    );

    testWidgets(
      'privacy policy dialog contains the correct URL as SelectableText',
      (tester) async {
        await tester.pumpWidget(_buildSettings());
        await tester.pump();

        await tester.ensureVisible(find.text('Privacy policy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Privacy policy'));
        await tester.pumpAndSettle();

        // The URL must be displayed inside a SelectableText widget.
        expect(
          find.widgetWithText(
            SelectableText,
            'https://gaurav-gandhi-2411.github.io/mindmeld-payloads/privacy.html',
          ),
          findsOneWidget,
          reason: 'Dialog must contain the privacy policy URL',
        );
      },
    );

    testWidgets(
      'privacy policy dialog can be dismissed via Close button',
      (tester) async {
        await tester.pumpWidget(_buildSettings());
        await tester.pump();

        await tester.ensureVisible(find.text('Privacy policy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Privacy policy'));
        await tester.pumpAndSettle();

        // Dismiss the dialog.
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // Dialog must be gone.
        expect(find.byType(AlertDialog), findsNothing);
      },
    );
  });
}
