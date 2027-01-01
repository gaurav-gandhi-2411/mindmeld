/// Leaving a group: what the player sees.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/leave_client.dart';

const _failed = "Couldn't confirm that you left the group — check your connection and try again.";

void main() {
  late LeaveClient client;
  late SocialService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'social_display_name': 'Me', 'notif_lang': 'en'});
    client = LeaveClient();
    service = SocialService(client: client, firebaseInitializer: () async => true);
    await service.ensureSignedIn();
  });

  group('group screen', () {
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: SocialHomeScreen(date: '2026-12-31', socialService: service),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Crew'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Leave group'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
    }

    Future<void> ask(WidgetTester tester) async {
      await tester.tap(find.text('Leave group'));
      await tester.pumpAndSettle();
    }

    testWidgets('heads the board with its date, without calling it today', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: SocialHomeScreen(date: '2026-12-31', socialService: service),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Crew'));
      await tester.pumpAndSettle();
      expect(find.text('Thu, Dec 31'), findsOneWidget);
    });

    testWidgets('Cancel changes nothing', (tester) async {
      await open(tester);
      await ask(tester);
      expect(find.textContaining('The group stays, even if you are its last member.'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(client.writes, isEmpty);
      expect(find.text('Leave group'), findsOneWidget);
    });

    testWidgets('leaving returns to the list, reloaded without the group', (tester) async {
      await open(tester);
      await ask(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave group'));
      await tester.pumpAndSettle();
      expect(find.text('You left "Crew".'), findsOneWidget);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, const Duration(seconds: 4));
      expect(find.text('Play with friends'), findsOneWidget);
      expect(find.text('Crew'), findsNothing);
      expect(find.text('Office'), findsOneWidget);
    });

    testWidgets('coming back without leaving reloads the list, with no spinner', (tester) async {
      await open(tester);
      client.groups['g3'] = ['me'];
      client.names['g3'] = 'Cousins';
      client.slowRead = Completer();
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Office'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      client.slowRead!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Cousins'), findsOneWidget);
    });

    testWidgets('a failed reload on coming back keeps the list', (tester) async {
      await open(tester);
      client.offline = true;
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Crew'), findsOneWidget);
      expect(find.text('Office'), findsOneWidget);
    });

    testWidgets('a leaderboard that fails to load still offers leaving', (tester) async {
      client.resultsFail = true;
      await open(tester);
      expect(find.text('Could not load the leaderboard.'), findsOneWidget);
      await ask(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave group'));
      await tester.pumpAndSettle();
      expect(find.text('You left "Crew".'), findsOneWidget);
      expect(client.writes, ['leave g1']);
    });

    testWidgets('a failure says so, stays on the group and can be retried', (tester) async {
      client.leaveFails = true;
      await open(tester);
      await ask(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave group'));
      await tester.pumpAndSettle();
      expect(find.text(_failed), findsOneWidget);
      expect(find.text('Leave group'), findsOneWidget);

      client.leaveFails = false;
      ScaffoldMessenger.of(tester.element(find.text('Leave group'))).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await ask(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave group'));
      await tester.pumpAndSettle();
      expect(find.text('You left "Crew".'), findsOneWidget);
    });

    testWidgets('while leaving, the button and going back are blocked', (tester) async {
      client.slowLeave = Completer();
      await open(tester);
      await ask(tester);
      final confirm = find.widgetWithText(FilledButton, 'Leave group');
      await tester.tap(confirm);
      await tester.tap(confirm, warnIfMissed: false);
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('Leaving…'), warnIfMissed: false);
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Leaving…'), findsOneWidget);

      client.slowLeave!.complete();
      await tester.pumpAndSettle();
      expect(client.writes, ['leave g1']);
    });

    testWidgets('with no answer, says the leave may still happen', (tester) async {
      client.noAnswer = true;
      await open(tester);
      await ask(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave group'));
      await tester.pumpAndSettle();
      expect(find.textContaining('You may still leave this group once'), findsOneWidget);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, const Duration(seconds: 10));
      expect(find.text('Leave group'), findsOneWidget);
    });

    testWidgets('gives up after 20 s on a result stuck posting, without leaving', (tester) async {
      client.slowWrite = Completer();
      // Two, so that posting takes longer than one write's own 20 s limit.
      for (final date in ['2026-12-30', '2026-12-31']) {
        await UnpostedResults.add(UnpostedResult(
          date: date,
          outcome: 'win',
          guessesUsed: 3,
          par: 4,
          scoreVsPar: -1,
          lang: 'en',
        ));
      }
      await open(tester);
      await ask(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave group'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 21));
      expect(find.text(_failed), findsOneWidget);
      expect(find.text('Leave group'), findsOneWidget);
      expect(client.writes, isNot(contains('leave g1')));
      client.slowWrite!.complete();
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('fits 390px with large text and a long name', (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      client.names['g1'] = 'W' * 60;
      await tester.pumpWidget(MaterialApp(
        home: SocialHomeScreen(date: '2026-12-31', socialService: service),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('W' * 60));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Leave group'),
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await ask(tester);
      expect(find.widgetWithText(FilledButton, 'Leave group'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
