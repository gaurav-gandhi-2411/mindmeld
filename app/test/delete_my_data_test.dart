/// "Delete my data": what it says it deleted, what it remembers when it stops part way, and what is
/// blocked until it is finished or forgotten.
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:mindmeld/features/social/group_leaderboard_screen.dart';
import 'package:mindmeld/features/social/join_flow_screen.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/notifications/notification_client.dart';
import 'package:mindmeld/notifications/notification_service.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unfinished_deletion.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/leave_client.dart';
import 'support/pump_until.dart';
import 'support/test_prefs.dart';

const _markerKey = 'social_unfinished_deletion';

class _Client extends LeaveClient {
  _Client() {
    groups
      ..clear()
      ..addAll({
        'g1': ['me', 'bo'],
        'g2': ['me'],
        'g3': ['me'],
      });
    names['g3'] = 'Family';
  }

  /// Groups whose leave the server refuses, and one whose leave gets no answer.
  final refused = <String>{};
  String? unanswered;
  bool profileFails = false;
  bool profileDeleted = false;
  String refusal = 'permission-denied';

  /// If set, looking up an invite code waits for it.
  Completer<void>? slowCode;

  @override
  Future<String?> resolveCode(String code) async {
    await slowCode?.future;
    return null;
  }

  /// The marker as saved when the first delete request went out.
  String? markerAtFirstRequest;

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    markerAtFirstRequest ??= (await SharedPreferences.getInstance()).getString(_markerKey);
    if (refused.contains(groupId)) {
      calls.add('leave $groupId');
      throw FirebaseException(plugin: 'cloud_firestore', code: refusal);
    }
    if (unanswered == groupId) {
      calls.add('leave $groupId');
      throw TimeoutException(null);
    }
    await super.leaveGroup(groupId: groupId, uid: uid);
  }

  @override
  Future<void> deleteOwnProfile(String uid) async {
    calls.add('profile');
    if (profileFails) throw TimeoutException(null);
    profileDeleted = true;
  }
}

class _NoNotifications extends Fake implements NotificationClient {
  int writes = 0;
  int asked = 0;

  @override
  Future<NotifPermission> requestPermission() async {
    asked++;
    return NotifPermission.denied;
  }

  @override
  Future<NotifPermission> currentPermission() async => NotifPermission.notDetermined;

  @override
  Future<void> writeOptOut({required String uid}) async => writes++;
}

void main() {
  late _Client client;
  late SocialService service;
  var firebaseStarts = 0;
  var connects = true;

  SocialService newService() => SocialService(
        client: client,
        firebaseInitializer: () async {
          firebaseStarts++;
          return connects;
        },
      );

  setUp(() {
    UnfinishedDeletion.running.value = null;
    SharedPreferences.setMockInitialValues({'social_display_name': 'Me'});
    client = _Client();
    firebaseStarts = 0;
    connects = true;
    service = newService();
  });

  Future<(int, int)?> marker() async {
    final m = await UnfinishedDeletion.load();
    return m == null ? null : (m.done, m.total);
  }

  Future<DeleteMyDataStatus> delete() async => (await service.deleteMyData()).status;

  Widget settings([SocialService? s]) => SettingsScreen(
        currentLang: 'en',
        onLangChanged: (_) {},
        onReplayOnboarding: () {},
        notificationService:
            NotificationService(client: _NoNotifications(), socialService: s ?? service),
        socialService: s ?? service,
      );

  Widget friends([SocialService? s]) =>
      SocialHomeScreen(date: '2027-01-02', socialService: s ?? service);

  Future<void> show(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(MaterialApp(home: screen));
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  /// Taps the row and waits for the dialog: the row reads the saved marker first.
  Future<void> openDialog(WidgetTester tester) async {
    await scrollTo(tester, find.text('Delete my data'));
    await tester.tap(find.text('Delete my data'));
    await pumpUntil(tester, () => find.text('Delete my data?').evaluate().isNotEmpty, 'the dialog');
  }

  Future<void> confirmDelete(WidgetTester tester) async {
    await openDialog(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
  }

  group('what is saved and counted', () {
    test('success deletes everything and leaves no marker', () async {
      final result = await service.deleteMyData();
      expect((result.status, result.total), (DeleteMyDataStatus.success, 3));
      expect(client.profileDeleted, isTrue);
      expect(await marker(), isNull);
      expect(await service.cachedDisplayName(), isNull);
    });

    test('the marker is saved, counts only, before the first delete request', () async {
      await service.deleteMyData();
      expect(client.markerAtFirstRequest, '{"total":3,"done":0}');
    });

    test('could not connect before any request: nothing deleted, nothing marked', () async {
      client.offline = true;
      expect(await delete(), DeleteMyDataStatus.offline);
      expect(client.writes, isEmpty);
      expect(await marker(), isNull);
    });

    test('no answer stops there; a late success is counted on the next try', () async {
      client.unanswered = 'g2';
      expect(await delete(), DeleteMyDataStatus.unfinished);
      expect(await marker(), (1, 3));
      expect(client.calls, isNot(contains('leave g3')));
      expect(client.profileDeleted, isFalse);

      // The unanswered request goes through after all, and the next one gets no answer.
      client.groups['g2']!.remove('me');
      client.unanswered = 'g3';
      expect(await delete(), DeleteMyDataStatus.unfinished);
      expect(await marker(), (2, 3));

      client.unanswered = null;
      final result = await service.deleteMyData();
      expect((result.status, result.total), (DeleteMyDataStatus.success, 3));
      expect(await marker(), isNull);
    });

    for (final code in ['permission-denied', 'failed-precondition', 'not-found', 'aborted']) {
      test('a refusal by one group ($code) does not stop the others; the profile waits', () async {
        client
          ..refused.add('g1')
          ..refusal = code;
        expect(await delete(), DeleteMyDataStatus.unfinished);
        expect(await marker(), (2, 3));
        expect(client.calls, containsAll(['leave g2', 'leave g3']));
        expect(client.calls, isNot(contains('profile')));
      });
    }

    test('a marker that cannot be saved means no request, and none is claimed', () async {
      useTestPrefs({'social_display_name': 'Me'}, refused: _markerKey);
      expect(await delete(), DeleteMyDataStatus.offline);
      expect(client.writes, isEmpty);
    });

    test('while it runs, create, join and a preview are refused at once, marker or not', () async {
      final slow = client.slowRead = Completer<void>(); // no marker is saved yet.
      final deleting = service.deleteMyData();
      await pumpEventQueue();
      expect(await marker(), isNull);
      expect(
        (await service.createGroup(groupName: 'New', displayName: 'Me', today: () => null)).status,
        CreateGroupStatus.deletionUnfinished,
      );
      expect(
        (await service.joinByCode(code: 'CODE23', displayName: 'Me', today: () => null)).status,
        JoinCodeStatus.deletionUnfinished,
      );
      expect(
        (await service.previewGroupForCode('CODE23')).status,
        JoinCodeStatus.deletionUnfinished,
      );
      slow.complete();
      expect((await deleting).isSuccess, isTrue);
    });

    test('added to more groups meanwhile: done never goes back or passes the total', () async {
      client.unanswered = 'g2';
      await service.deleteMyData();
      for (final id in ['g4', 'g5', 'g6']) {
        client.groups[id] = ['me'];
        client.names[id] = id;
      }
      client.unanswered = 'g2';
      await service.deleteMyData();
      expect(await marker(), (1, 6));
    });

    test('a retry that cannot connect keeps the marker and does not claim nothing', () async {
      client.unanswered = 'g2';
      await service.deleteMyData();
      client.offline = true;
      final result = await service.deleteMyData();
      expect((result.status, result.done, result.total), (DeleteMyDataStatus.unfinished, 1, 3));

      connects = false;
      final result2 = await newService().deleteMyData();
      expect(result2.status, DeleteMyDataStatus.unfinished);
      expect(await marker(), (1, 3));
    });

    test('a retry runs when the cached name is already gone', () async {
      SharedPreferences.setMockInitialValues({_markerKey: '{"total":3,"done":3}'});
      client.groups.clear();
      expect(await delete(), DeleteMyDataStatus.success);
      expect(client.profileDeleted, isTrue);
      expect(await marker(), isNull);
    });
  });

  group('while marked', () {
    Future<void> stopPartWay() async {
      client.unanswered = 'g1';
      await service.deleteMyData();
      client.calls.clear();
    }

    test('nothing is posted, and it is again after Keep my data', () async {
      await stopPartWay();
      const result = UnpostedResult(
        date: '2027-01-02',
        outcome: 'win',
        guessesUsed: 3,
        par: 4,
        scoreVsPar: -1,
        lang: 'en',
      );
      await service.keepResult(result);
      await service.sendWaiting();
      await service.myGroups();
      await pumpEventQueue();
      expect(client.posted, isEmpty);

      await service.keepMyData();
      expect(await marker(), isNull);
      await service.sendWaiting();
      expect(client.posted, contains('g1/2027-01-02'));
    });

    test('create, join and an invite preview are refused without a request', () async {
      await stopPartWay();
      expect(
        (await service.createGroup(groupName: 'New', displayName: 'Me', today: () => null)).status,
        CreateGroupStatus.deletionUnfinished,
      );
      expect(
        (await service.joinByCode(code: 'CODE23', displayName: 'Me', today: () => null)).status,
        JoinCodeStatus.deletionUnfinished,
      );
      expect(
        (await service.previewGroupForCode('CODE23')).status,
        JoinCodeStatus.deletionUnfinished,
      );
      expect(client.calls, isEmpty);
      expect(await marker(), (0, 3));
    });

    test('the reminder switch does not write the profile again', () async {
      await stopPartWay();
      final notifications = _NoNotifications();
      final reminders = NotificationService(client: notifications, socialService: service);
      await reminders.optOut();
      expect(notifications.writes, 0);
    });

    test('turning reminders on is refused before anything is asked', () async {
      await stopPartWay();
      final notifications = _NoNotifications();
      final reminders = NotificationService(
        client: notifications,
        socialService: service,
        iosNotInstalledCheck: () => false,
        vapidKey: 'key',
      );
      expect(await reminders.optIn(lang: 'en'), OptInResult.deletionUnfinished);
      expect(notifications.asked, 0);
    });
  });

  group('Settings', () {
    testWidgets('shows "Deleting…" and the group, also after switching tabs', (tester) async {
      final semantics = tester.ensureSemantics();
      final slow = client.slowLeave = Completer<void>();
      final tab = ValueNotifier(0);
      await show(
        tester,
        ValueListenableBuilder(
          valueListenable: tab,
          builder: (_, index, _) =>
              IndexedStack(index: index, children: [settings(), const SizedBox()]),
        ),
      );
      await openDialog(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Deleting…'), findsOneWidget);
      expect(find.text('Group 1 of 3'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.getSemantics(find.text('Deleting…')),
        isSemantics(isLiveRegion: true),
      );

      tab.value = 1;
      await tester.pump();
      tab.value = 0;
      await tester.pump();
      expect(find.text('Group 1 of 3'), findsOneWidget);

      slow.complete();
      await tester.pumpAndSettle();
      expect(
        find.text('Deleted your display name, and your place and results in 3 groups.'),
        findsOneWidget,
      );
      expect(find.text('Removes your name, your place in groups and your results from our servers'), findsOneWidget);
      semantics.dispose();
    });

    for (final (name, fail, message) in <(String, void Function(_Client), String)>[
      (
        'nothing sent',
        (c) => c.offline = true,
        'Something went wrong, so nothing was deleted this time. Check your connection and '
            'try again.',
      ),
      (
        'first group unanswered',
        (c) => c.unanswered = 'g1',
        'Not finished: no group is confirmed deleted yet (0 of 3). Your results and display name '
            'may still be stored. Tap "Delete my data" in Settings to finish.',
      ),
      (
        'part way',
        (c) => c.unanswered = 'g3',
        'Deleted from 2 of 3 groups. Not finished: the rest, including your display name, may '
            'still be stored. Tap "Delete my data" in Settings to finish.',
      ),
      (
        'profile failed',
        (c) => c.profileFails = true,
        'Deleted from all 3 groups, but your profile, including your display name, may still be '
            'stored. Tap "Delete my data" in Settings to finish.',
      ),
    ]) {
      testWidgets('message: $name', (tester) async {
        fail(client);
        await show(tester, settings());
        await confirmDelete(tester);
        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('after Keep my data, going offline claims nothing about before', (tester) async {
      client.unanswered = 'g3';
      await service.deleteMyData();
      await service.keepMyData();
      client.offline = true;
      await show(tester, settings());
      await confirmDelete(tester);
      expect(find.textContaining('nothing was deleted this time'), findsOneWidget);
      expect(find.textContaining('deleted yet'), findsNothing);
    });

    testWidgets('shows a deletion started elsewhere before anything is saved', (tester) async {
      final slow = client.slowRead = Completer<void>();
      await show(tester, settings());
      await scrollTo(tester, find.text('Delete my data'));
      unawaited(service.deleteMyData());
      await tester.pump();
      await tester.pump();
      expect(find.text('Deleting…'), findsOneWidget);
      slow.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('waiting behind a join does not say it is deleting', (tester) async {
      final slow = client.slowCode = Completer<void>();
      await show(tester, settings());
      await scrollTo(tester, find.text('Delete my data'));
      unawaited(service.joinByCode(code: 'CODE23', displayName: 'Me', today: () => null));
      await tester.pump();
      unawaited(service.deleteMyData());
      await tester.pump();
      await tester.pump();
      expect(find.text('Waiting for another request…'), findsOneWidget);
      expect(find.text('Deleting…'), findsNothing);
      slow.complete();
      await tester.pumpAndSettle();
      expect(client.profileDeleted, isTrue);
    });

    testWidgets('storage that cannot be read does not leave the spinner up', (tester) async {
      final store = useTestPrefs({'social_display_name': 'Me'});
      final slow = client.slowLeave = Completer<void>();
      await show(tester, settings());
      await scrollTo(tester, find.text('Delete my data'));
      unawaited(service.deleteMyData());
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Deleting…'), findsOneWidget);
      store.failReads = true;
      slow.complete();
      await tester.pumpAndSettle();
      expect(find.text('Deleting…'), findsNothing);
      expect(find.text('Delete my data'), findsOneWidget);
    });

    testWidgets('a double tap on the row opens one dialog', (tester) async {
      // Slow storage, so that the second tap comes before the first one's dialog.
      useTestPrefs({'social_display_name': 'Me'}, readDelay: const Duration(seconds: 1));
      await tester.pumpWidget(MaterialApp(home: settings()));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('Delete my data'));
      await tester.tap(find.text('Delete my data'));
      await tester.tap(find.text('Delete my data'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Delete my data?'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30)); // the slow reads still out.
    });

    testWidgets('a marker forgotten in another tab means the dialog again', (tester) async {
      client.unanswered = 'g2';
      await service.deleteMyData();
      client
        ..unanswered = null
        ..calls.clear();
      await show(tester, settings());
      await scrollTo(tester, find.textContaining('Tap to finish.'));
      // Another tab: the saved value goes without this one being told.
      await (await SharedPreferences.getInstance()).remove(_markerKey);

      await tester.tap(find.textContaining('Tap to finish.'));
      await tester.pumpAndSettle();
      expect(find.text('Delete my data?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(client.calls, isEmpty);
      expect(find.textContaining('Tap to finish.'), findsNothing);
    });

    testWidgets('the finished line never comes back, however slow storage is', (tester) async {
      client.groups.remove('g1');
      useTestPrefs(
        {'social_display_name': 'Me', _markerKey: '{"total":3,"done":1}'},
        readDelay: const Duration(seconds: 1),
      );
      await tester.pumpWidget(MaterialApp(home: settings()));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      final row = find.textContaining('Tap to finish.');
      await scrollTo(tester, row);
      await tester.tap(row);
      var framesAfter = 0;
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (client.profileDeleted) {
          framesAfter++;
          expect(row, findsNothing, reason: 'frame $i');
        }
      }
      expect(framesAfter, greaterThan(20));
      await tester.pump(const Duration(seconds: 30)); // the slow reads still out.
    });

    testWidgets('a double tap starts one deletion', (tester) async {
      client.unanswered = 'g2';
      await service.deleteMyData();
      client
        ..unanswered = null
        ..calls.clear();
      await show(tester, settings());
      final row = find.textContaining('Tap to finish.');
      await scrollTo(tester, row);
      await tester.tap(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(client.calls.where((c) => c == 'profile'), hasLength(1));
    });

    testWidgets('a new visit reads as unfinished, and one tap finishes it', (tester) async {
      client.unanswered = 'g2';
      await service.deleteMyData();
      client.unanswered = null;

      await show(tester, settings(newService()));
      final row = find.textContaining('Deleted from 1 of 3 groups.');
      await scrollTo(tester, row);
      expect(find.textContaining('Tap to finish.'), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(find.text('Delete my data?'), findsNothing);
      expect(client.profileDeleted, isTrue);
      expect(await marker(), isNull);
    });
  });

  group('Friends', () {
    Future<void> markUnfinished() async {
      client.unanswered = 'g2';
      await service.deleteMyData();
      client
        ..unanswered = null
        ..calls.clear();
    }

    testWidgets('Finish deleting finishes, and the card goes', (tester) async {
      await markUnfinished();
      await show(tester, friends(newService()));
      expect(find.textContaining('Deleted from 1 of 3 groups.'), findsOneWidget);

      await tester.tap(find.text('Finish deleting'));
      await tester.pumpAndSettle();
      expect(client.profileDeleted, isTrue);
      expect(find.text('Finish deleting'), findsNothing);
      expect(find.text('Office'), findsNothing);
    });

    testWidgets('Keep my data removes the marker and deletes nothing more', (tester) async {
      await markUnfinished();
      await show(tester, friends());
      await tester.tap(find.text('Keep my data'));
      await tester.pumpAndSettle();

      expect(await marker(), isNull);
      expect(find.text('Keep my data'), findsNothing);
      expect(find.textContaining('What was already deleted stays deleted'), findsOneWidget);
      expect(client.writes.where((c) => c.startsWith('leave') || c == 'profile'), isEmpty);
    });

    /// Only the card's two choices: no board, no create, no join.
    Future<void> expectNothingElseOffered(WidgetTester tester) async {
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('Create another group'), findsNothing);
      expect(find.text('Create a group'), findsNothing);
      expect(find.text('Join a group'), findsNothing);
      if (find.text('Office').evaluate().isNotEmpty) {
        await tester.tap(find.text('Office'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(GroupLeaderboardScreen), findsNothing);
      }
    }

    testWidgets('a group that cannot be opened looks it, and can still be read', (tester) async {
      Color colour(String text) => tester
          .widget<RichText>(
              find.descendant(of: find.text(text), matching: find.byType(RichText)))
          .text
          .style!
          .color!;
      await markUnfinished();
      for (final brightness in Brightness.values) {
        final theme = buildWarmerTheme(brightness);
        final tokens = theme.extension<WarmerTokens>()!;
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: theme, home: friends()));
        await tester.pumpAndSettle();
        final tile = find.widgetWithText(ListTile, 'Office');
        expect(tester.widget<ListTile>(tile).enabled, isFalse, reason: brightness.name);
        expect(colour('Office'), tokens.text2, reason: brightness.name);
        final icon = tester.widget<Icon>(
            find.descendant(of: tile, matching: find.byIcon(Icons.groups)));
        expect(icon.color, tokens.text3, reason: brightness.name);
      }
      await tester.tap(find.text('Keep my data'));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(ListTile, 'Office');
      expect(tester.widget<ListTile>(tile).enabled, isTrue);
      expect(colour('Office'), isNot(buildWarmerTheme(Brightness.dark)
          .extension<WarmerTokens>()!
          .text2));
    });

    testWidgets('while unfinished, a game waiting to be sent cannot be looked up', (tester) async {
      await markUnfinished();
      await service.keepResult(const UnpostedResult(
        date: '2027-01-02',
        outcome: 'win',
        guessesUsed: 3,
        par: 4,
        scoreVsPar: -1,
        lang: 'en',
      ));
      await show(tester, friends());
      expect(find.text('Office'), findsOneWidget);
      await expectNothingElseOffered(tester);
      expect(client.posted, isEmpty);
    });

    testWidgets('the same while it runs, and with no groups left', (tester) async {
      await show(tester, friends());
      expect(find.text('Office'), findsOneWidget);
      final slow = client.slowLeave = Completer<void>();
      unawaited(service.deleteMyData());
      for (var i = 0; i < 6; i++) { // past the floating button's exit.
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Deleting…'), findsOneWidget);
      await expectNothingElseOffered(tester);
      slow.complete();
      await tester.pumpAndSettle();

      client.profileFails = true;
      client.groups['g9'] = ['me'];
      client.names['g9'] = 'Late';
      await service.deleteMyData();
      await show(tester, friends(newService()));
      expect(find.text('Finish deleting'), findsOneWidget);
      await expectNothingElseOffered(tester);
    });

    testWidgets('a double tap on Finish deleting starts one deletion', (tester) async {
      await markUnfinished();
      await show(tester, friends());
      await tester.tap(find.text('Finish deleting'));
      await tester.tap(find.text('Finish deleting'));
      await tester.pumpAndSettle();
      expect(client.calls.where((c) => c == 'profile'), hasLength(1));
    });

    testWidgets('Finish deleting after another tab kept the data deletes nothing', (tester) async {
      await markUnfinished();
      await show(tester, friends());
      await (await SharedPreferences.getInstance()).remove(_markerKey);
      await tester.tap(find.text('Finish deleting'));
      await tester.pumpAndSettle();
      expect(client.writes.where((c) => c.startsWith('leave') || c == 'profile'), isEmpty);
      expect(find.text('Finish deleting'), findsNothing);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('Create and Join open without waiting for saved storage', (tester) async {
      useTestPrefs(
        {'social_display_name': 'Me'},
        readDelay: const Duration(seconds: 3),
      );
      client.groups.clear();
      await tester.pumpWidget(MaterialApp(home: friends()));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      for (final button in ['Create a group', 'Join a group']) {
        await tester.tap(find.text(button));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget, reason: button);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      await tester.pump(const Duration(seconds: 30)); // the slow reads still out.
    });

    testWidgets('an invite link says why', (tester) async {
      await markUnfinished();
      await show(
        tester,
        JoinFlowScreen(
          code: 'CODE23',
          date: '2027-01-02',
          lang: 'en',
          onDone: () {},
          onJoined: (_) {},
          socialService: service,
        ),
      );
      expect(find.text(kDeletionUnfinishedMessage), findsOneWidget);
      expect(client.calls, isEmpty);
    });
  });

  testWidgets('a player who never used Friends sees nothing new and connects to nothing',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await show(
      tester,
      IndexedStack(children: [friends(), settings()]),
    );
    expect(find.text('Connect to play with friends'), findsOneWidget);
    expect(find.text('Finish deleting'), findsNothing);
    expect(find.text('Deleting…'), findsNothing);
    expect(firebaseStarts, 0);
    expect(client.calls, isEmpty);
  });

  group('320x568 at 200% text', () {
    Future<void> small(WidgetTester tester, Widget screen) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, screen);
    }

    setUp(() => SharedPreferences.setMockInitialValues({
          'social_display_name': 'Me',
          _markerKey: '{"total":3,"done":1}',
        }));

    testWidgets('Settings row and its message', (tester) async {
      client.unanswered = 'g1';
      await small(tester, settings());
      final row = find.textContaining('Tap to finish.');
      await scrollTo(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final label in ['Finish deleting', 'Keep my data']) {
      testWidgets('Friends card: $label', (tester) async {
        await small(tester, friends());
        await scrollTo(tester, find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(await marker(), isNull);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('invite screen', (tester) async {
      var done = false;
      await small(
        tester,
        JoinFlowScreen(
          code: 'CODE23',
          date: '2027-01-02',
          lang: 'en',
          onDone: () => done = true,
          onJoined: (_) {},
          socialService: service,
        ),
      );
      await scrollTo(tester, find.text('Back to Warmer'));
      await tester.tap(find.text('Back to Warmer'));
      expect(done, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
