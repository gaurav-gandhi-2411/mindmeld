/// Leaving a group: what is sent, what stays, and what an unanswered leave means.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/finish_game.dart';
import 'support/leave_client.dart';
import 'test_helpers.dart';

const _waiting = UnpostedResult(
  date: '2026-12-31',
  outcome: 'win',
  guessesUsed: 3,
  par: 4,
  scoreVsPar: -1,
  lang: 'en',
);

void main() {
  late LeaveClient client;
  late SocialService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'social_display_name': 'Me', 'notif_lang': 'en'});
    client = LeaveClient();
    service = SocialService(client: client, firebaseInitializer: () async => true);
    await service.ensureSignedIn();
  });

  Future<List<String>> waiting() async => [for (final r in await UnpostedResults.load()) r.date];

  group('leaveGroup', () {
    test('leaves in one step, after a server read', () async {
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.left);
      expect(client.calls, ['read', 'leave g1']);
    });

    test('offline, writes nothing', () async {
      client.offline = true;
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.unconfirmed);
      expect(client.calls, isEmpty);
    });

    test('can be repeated after a failure, and after it got through', () async {
      client.leaveFails = true;
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.unconfirmed);
      expect(client.groups['g1'], ['me', 'bo']);
      client.leaveFails = false;
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.left);
      client.calls.clear();
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.left);
      expect(client.writes, isEmpty);
    });

    test('after a lost answer, a retry succeeds without sending again', () async {
      client.answerLost = true;
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.unconfirmed);
      client.calls.clear();
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.left);
      expect(client.writes, isEmpty);
    });

    test('a leave still out when the client stops waiting is reported as such', () async {
      client.noAnswer = true;
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.noAnswer);
    });

    test('waits for a result still being posted, then leaves', () async {
      client.slowWrite = Completer();
      await UnpostedResults.add(_waiting);
      await service.myGroups(); // starts posting, without waiting for it.
      await pumpEventQueue();
      final leaving = service.leaveGroup('g1');
      await pumpEventQueue();
      expect(client.calls, isNot(contains('leave g1')));
      client.slowWrite!.complete();
      expect(await leaving, LeaveGroupStatus.left);
      expect(client.posted, ['g2/2026-12-31']);
    });

    for (final fails in [false, true]) {
      test('posts to other groups but not the one being left (leave fails: $fails)', () async {
        client
          ..slowLeave = Completer()
          ..leaveFails = fails;
        final leaving = service.leaveGroup('g1');
        await pumpEventQueue();
        await service.finishGame(
          date: '2026-12-31',
          outcome: 'win',
          guessesUsed: 3,
          par: 4,
          scoreVsPar: -1,
          lang: 'en',
        );
        expect(client.posted, ['g2/2026-12-31']);
        client.slowLeave!.complete();
        expect(await leaving, fails ? LeaveGroupStatus.unconfirmed : LeaveGroupStatus.left);
        // A failed leave does not lose it for g1; a group left no longer waits for it.
        expect(await waiting(), fails ? ['2026-12-31'] : isEmpty);
        await service.myGroups();
        await pumpEventQueue();
        expect(client.posted.contains('g1/2026-12-31'), fails);
        expect(await waiting(), isEmpty);
      });
    }

    test('changes nothing saved on the device', () async {
      initSqfliteFfi();
      final (db, Directory dir) = await openTestDb();
      addTearDown(() => closeTestDb(db, dir));
      await db.recordWin(lang: 'en', guessCount: 3, today: DateTime(2026, 12, 31));
      await UnpostedResults.add(_waiting);
      final prefs = await SharedPreferences.getInstance();
      Map<String, Object?> saved() => {for (final k in prefs.getKeys()) k: prefs.get(k)};
      final before = saved();

      expect(await service.leaveGroup('g1'), LeaveGroupStatus.left);

      expect(saved(), before);
      final stats = await AppPersistence.instance.loadStats('en');
      expect((stats.played, stats.currentStreak), (1, 1));
    });
  });
}
