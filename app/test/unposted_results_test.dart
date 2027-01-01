// A finished puzzle must reach the group later, however Friends failed at the time.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/social/social_client.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// The server: groups Alice belongs to, and `group/date/uid` -> outcome.
class _Server {
  final groups = <String>['g1'];
  final results = <String, String>{};

  /// The group an invite code leads to.
  String joining = 'g1';
}

class _Client implements SocialClient {
  _Client(this.server, {this.signedIn = true});

  final _Server server;
  bool signedIn;

  /// Groups whose writes fail, as on a dropped connection.
  final Set<String> broken = {};
  bool offline = false;

  /// If set, a write waits for it.
  Completer<void>? slowWrite;
  int writes = 0;

  @override
  String? get currentUid => signedIn ? 'alice' : null;

  @override
  Future<String> signInAnonymously() async => 'alice';

  @override
  Future<void> setDisplayName({required String uid, required String displayName}) async {}

  @override
  Future<String?> resolveCode(String code) async => server.joining;

  @override
  Future<void> joinGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    if (!server.groups.contains(groupId)) server.groups.add(groupId);
  }

  @override
  Future<SocialGroup?> getGroup(String groupId) async => _group(groupId, 'alice');

  @override
  Future<SocialGroup> createGroup({required String uid, required String name}) async {
    server.groups.add('g1');
    return _group('g1', uid);
  }

  SocialGroup _group(String id, String uid) =>
      SocialGroup(id: id, name: id, code: 'CODE', createdBy: uid, memberUids: [uid]);

  @override
  Future<void> deleteOwnProfile(String uid) async {}

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    server.results.removeWhere((key, _) => key.startsWith('$groupId/'));
    server.groups.remove(groupId);
  }

  @override
  Future<List<SocialGroup>> myGroups(String uid) async {
    if (offline) throw StateError('unavailable');
    return [
      for (final id in server.groups)
        SocialGroup(id: id, name: id, code: 'CODE', createdBy: uid, memberUids: [uid]),
    ];
  }

  @override
  Future<void> writeResult({
    required String groupId,
    required String date,
    required String uid,
    required String displayName,
    required String outcome,
    required int guessesUsed,
    required int par,
    required int scoreVsPar,
    required String lang,
  }) async {
    writes++;
    await slowWrite?.future;
    if (offline || broken.contains(groupId)) throw StateError('unavailable');
    if (server.results.containsKey('$groupId/$date/$uid')) throw StateError('permission-denied');
    server.results['$groupId/$date/$uid'] = '$outcome in $guessesUsed ($lang)';
  }

  @override
  Future<bool> hasResult({
    required String groupId,
    required String date,
    required String uid,
  }) async {
    if (offline || broken.contains(groupId)) throw StateError('unavailable');
    return server.results.containsKey('$groupId/$date/$uid');
  }

  @override
  Future<Map<String, LeaderboardEntry>> fetchResults({
    required String groupId,
    required String date,
  }) async =>
      {
        for (final e in server.results.entries)
          if (e.key.startsWith('$groupId/$date/'))
            e.key.split('/').last: LeaderboardEntry(
              uid: e.key.split('/').last,
              displayName: 'Alice',
              played: true,
            ),
      };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Server server;
  setUp(() {
    server = _Server();
    SharedPreferences.setMockInitialValues({'social_display_name': 'Alice'});
  });

  Future<void> finish(SocialService s, {String date = '2026-12-30', String outcome = 'win', String lang = 'en'}) =>
      s.writeResultToAllGroups(
        date: date, outcome: outcome, guessesUsed: 3, par: 4, scoreVsPar: -1, lang: lang,
      );

  /// The player comes back later with a working connection and opens Friends.
  Future<void> openFriendsLater() async {
    final later = SocialService(client: _Client(server), firebaseInitializer: () async => true);
    expect(await later.resumeIdentity(), isTrue);
    await later.myGroups();
    await pumpEventQueue();
  }

  Future<List<String>> waiting() async => [for (final r in await UnpostedResults.load()) r.date];

  final failures = <String, SocialService Function(_Server)>{
    'offline': (s) =>
        SocialService(client: _Client(s)..offline = true, firebaseInitializer: () async => true),
    'Firebase failed to load': (s) =>
        SocialService(client: _Client(s), firebaseInitializer: () async => false),
    'the Firebase load threw': (s) => SocialService(
        client: _Client(s), firebaseInitializer: () async => throw StateError('no script')),
    // Firebase's sign-in file did not load, or sign-in was not restored yet.
    'Firebase loaded but the player was not signed in': (s) => SocialService(
        client: _Client(s, signedIn: false), firebaseInitializer: () async => true),
    'the group could not be written': (s) => SocialService(
        client: _Client(s)..broken.add('g1'), firebaseInitializer: () async => true),
  };
  for (final MapEntry(key: name, value: build) in failures.entries) {
    test('a result finished while $name appears in the group later', () async {
      await finish(build(server));
      expect(server.results, isEmpty);
      expect(await waiting(), ['2026-12-30']);

      await openFriendsLater();
      expect(server.results, {'g1/2026-12-30/alice': 'win in 3 (en)'});
      expect(await waiting(), isEmpty);
    });
  }

  test('a result survives closing the page while Firebase is still loading', () async {
    unawaited(finish(SocialService(
      client: _Client(server),
      firebaseInitializer: () => Completer<bool>().future, // never finishes
    )));
    await pumpEventQueue();
    await openFriendsLater();
    expect(server.results, {'g1/2026-12-30/alice': 'win in 3 (en)'});
  });

  test('the next finished puzzle also posts the ones that waited', () async {
    final offline =
        SocialService(client: _Client(server)..offline = true, firebaseInitializer: () async => true);
    await finish(offline, date: '2026-12-28', outcome: 'loss');
    await finish(offline, date: '2026-12-29');
    await finish(SocialService(client: _Client(server), firebaseInitializer: () async => true));
    expect(server.results.keys,
        {'g1/2026-12-28/alice', 'g1/2026-12-29/alice', 'g1/2026-12-30/alice'});
    expect(server.results['g1/2026-12-28/alice'], 'loss in 3 (en)');
    expect(await waiting(), isEmpty);
  });

  test('if one of two groups fails, the result waits for that one', () async {
    server.groups.add('g2');
    await finish(SocialService(
        client: _Client(server)..broken.add('g2'), firebaseInitializer: () async => true));
    expect(server.results.keys, {'g1/2026-12-30/alice'});
    expect(await waiting(), ['2026-12-30']);

    await openFriendsLater();
    expect(server.results.keys, {'g1/2026-12-30/alice', 'g2/2026-12-30/alice'});
    expect(await waiting(), isEmpty);
  });

  test('the first result of a day is the one that counts', () async {
    final offline =
        SocialService(client: _Client(server)..offline = true, firebaseInitializer: () async => true);
    await finish(offline, lang: 'hi-en');
    await finish(offline, outcome: 'loss');
    await openFriendsLater();
    expect(server.results, {'g1/2026-12-30/alice': 'win in 3 (hi-en)'});

    await finish(SocialService(client: _Client(server), firebaseInitializer: () async => true),
        outcome: 'loss');
    expect(server.results, {'g1/2026-12-30/alice': 'win in 3 (hi-en)'});
    expect(await waiting(), isEmpty, reason: 'the group already has that day, so nothing waits');
  });

  test('Delete my data also deletes results that wait', () async {
    await finish(failures['offline']!(server));
    server.groups.clear();
    final service = SocialService(client: _Client(server), firebaseInitializer: () async => true);
    expect(await waiting(), ['2026-12-30']);
    expect((await service.deleteMyData()).status, DeleteMyDataStatus.success);
    expect(await waiting(), isEmpty);
  });

  test('Delete my data waits for a result being posted, so none is left behind', () async {
    final offline = failures['offline']!(server);
    await finish(offline, date: '2026-12-29');
    await finish(offline);
    final client = _Client(server)..slowWrite = Completer<void>();
    final service = SocialService(client: client, firebaseInitializer: () async => true);
    await service.resumeIdentity();
    await service.myGroups(); // starts posting
    await pumpEventQueue();
    expect(client.writes, 1);
    final deleted = service.deleteMyData();
    await pumpEventQueue();
    client.slowWrite!.complete();
    expect((await deleted).status, DeleteMyDataStatus.success);
    await pumpEventQueue();
    expect(client.writes, 1, reason: 'the second result must not be sent once deletion has started');
    expect(server.results, isEmpty);
    expect(await waiting(), isEmpty);
  });

  test('opening Friends with no group and nothing waiting is not an error', () async {
    server.groups.clear();
    await openFriendsLater(); // an uncaught error would fail this test
    expect(await waiting(), isEmpty);
  });

  test('a player with a name but no group yet keeps the latest result for the group they join', () async {
    server.groups.clear();
    final offline = failures['offline']!(server);
    await finish(offline, date: '2026-12-28');
    await finish(offline, date: '2026-12-29');
    final service = SocialService(client: _Client(server), firebaseInitializer: () async => true);
    await finish(service);
    expect(await waiting(), ['2026-12-30']);

    server.groups.add('g1');
    await service.myGroups();
    await pumpEventQueue();
    expect(server.results.keys, {'g1/2026-12-30/alice'});
    expect(await waiting(), isEmpty);
  });

  test('a result saved by another tab is not overwritten', () async {
    final offline = failures['offline']!(server);
    await finish(offline, date: '2026-12-28');
    final store = SharedPreferencesStorePlatform.instance;
    final saved = (await store.getAll())['flutter.social_unposted_results']! as String;
    await store.setValue('String', 'flutter.social_unposted_results',
        saved.replaceFirst('2026-12-28', '2026-12-29')); // the other tab
    await finish(offline);
    expect(await waiting(), ['2026-12-29', '2026-12-30']);
  });

  group('a player who has not used Friends', () {
    SocialService solo(_Client client) => SocialService(
          client: client,
          firebaseInitializer: () async => fail('Firebase was loaded'),
        );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      server.groups.clear();
    });

    test('the result is kept on the device, and nothing is loaded or sent', () async {
      final client = _Client(server);
      await finish(solo(client));
      expect(await waiting(), ['2026-12-30']);
      expect(client.writes, 0);
    });

    /// Finishes yesterday's and today's puzzle, then returns the service that adds a group.
    Future<SocialService> playTwoDays() async {
      final service = solo(_Client(server));
      await finish(service, date: '2026-12-29');
      await finish(service);
      return SocialService(
        client: _Client(server),
        firebaseInitializer: () async => true,
        now: () => DateTime(2026, 12, 30, 18),
      );
    }

    final firstGroup = <String, Future<void> Function(SocialService)>{
      'creating': (s) async => expect(
          (await s.createGroup(groupName: 'Crew', displayName: 'Alice')).status,
          CreateGroupStatus.success),
      'joining': (s) async => expect(
          (await s.joinByCode(code: 'CODE', displayName: 'Alice')).status, JoinCodeStatus.success),
    };
    for (final MapEntry(key: how, value: add) in firstGroup.entries) {
      test('$how a first group posts today\'s result and nothing older', () async {
        await add(await playTwoDays());
        // Already there, with no waiting: the group page opens next.
        expect(server.results, {'g1/2026-12-30/alice': 'win in 3 (en)'});
        expect(await waiting(), isEmpty);
      });
    }

    test('a result from an earlier day never reaches a first group', () async {
      await finish(solo(_Client(server)), date: '2026-12-29');
      final service = SocialService(
        client: _Client(server),
        firebaseInitializer: () async => true,
        now: () => DateTime(2026, 12, 30),
      );
      await service.joinByCode(code: 'CODE', displayName: 'Alice');
      await service.myGroups();
      await pumpEventQueue();
      expect(server.results, isEmpty);
      expect(await waiting(), isEmpty);
    });

    test('Delete my data clears the kept result', () async {
      final service = solo(_Client(server));
      await finish(service);
      expect((await service.deleteMyData()).status, DeleteMyDataStatus.notSignedIn);
      expect(await waiting(), isEmpty);
    });
  });

  test('joining another group does not give it the results waiting for the first', () async {
    await finish(failures['offline']!(server), date: '2026-12-29');
    final service = SocialService(
      client: _Client(server),
      firebaseInitializer: () async => true,
      now: () => DateTime(2026, 12, 30),
    );
    server.joining = 'g2';
    await service.joinByCode(code: 'CODE', displayName: 'Alice');
    await pumpEventQueue();
    expect(server.results.keys, {'g1/2026-12-29/alice'});
    expect(await waiting(), isEmpty);
  });

  test('after Delete my data, a finished puzzle is not sent', () async {
    final client = _Client(server);
    final service = SocialService(client: client, firebaseInitializer: () async => true);
    await service.resumeIdentity();
    expect((await service.deleteMyData()).status, DeleteMyDataStatus.success);
    await finish(service);
    // A later visit has only the device to go by, and must not load Firebase.
    await finish(SocialService(client: client, firebaseInitializer: () async => fail('loaded')),
        date: '2026-12-31');
    expect(client.writes, 0);
    expect(server.results, isEmpty);
  });

  test('at most 30 results wait, and an unreadable list does not stop new ones', () async {
    final offline =
        SocialService(client: _Client(server)..offline = true, firebaseInitializer: () async => true);
    for (var d = 1; d <= 31; d++) {
      await finish(offline, date: '2026-10-${'$d'.padLeft(2, '0')}');
    }
    final dates = await waiting();
    expect(dates.length, 30);
    expect(dates.last, '2026-10-31');

    SharedPreferences.setMockInitialValues(
        {'social_display_name': 'Alice', 'social_unposted_results': '{broken'});
    await finish(offline);
    expect(await waiting(), ['2026-12-30']);
  });
}
