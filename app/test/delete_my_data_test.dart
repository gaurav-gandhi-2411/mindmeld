/// "Delete my data": what it says it deleted, what it remembers when it stops part way, and what is
/// blocked until it is finished or forgotten.
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:mindmeld/features/social/join_flow_screen.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/notifications/notification_client.dart';
import 'package:mindmeld/notifications/notification_service.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unfinished_deletion.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/leave_client.dart';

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

  /// The marker as saved when the first delete request went out.
  String? markerAtFirstRequest;

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    markerAtFirstRequest ??= (await SharedPreferences.getInstance()).getString(_markerKey);
    if (refused.contains(groupId)) {
      calls.add('leave $groupId');
      throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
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

  Future<void> confirmDelete(WidgetTester tester) async {
    await scrollTo(tester, find.text('Delete my data'));
    await tester.tap(find.text('Delete my data'));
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

    test('a refusal by one group does not stop the others; the profile waits', () async {
      client.refused.add('g1');
      expect(await delete(), DeleteMyDataStatus.unfinished);
      expect(await marker(), (2, 3));
      expect(client.calls, containsAll(['leave g2', 'leave g3']));
      expect(client.calls, isNot(contains('profile')));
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
      await scrollTo(tester, find.text('Delete my data'));
      await tester.tap(find.text('Delete my data'));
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
      expect(find.text('Removes your social data from our servers'), findsOneWidget);
      semantics.dispose();
    });

    for (final (name, fail, message) in <(String, void Function(_Client), String)>[
      (
        'nothing sent',
        (c) => c.offline = true,
        "Couldn't connect. Nothing was deleted yet. Try again later.",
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

    testWidgets('Create and Join say why before asking for a name', (tester) async {
      await markUnfinished();
      await show(tester, friends());
      await tester.tap(find.byTooltip('Join a group'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(kDeletionUnfinishedMessage), findsOneWidget);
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
