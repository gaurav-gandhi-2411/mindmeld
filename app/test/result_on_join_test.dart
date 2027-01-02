// Joining or creating a group sends it today's finished result, and only today's; a result that
// could not be sent is neither lost nor sent to a group it was not for.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/social/group_leaderboard_screen.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:mindmeld/social/unposted_results.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/types.dart';

import 'support/finish_game.dart';
import 'support/group_server.dart';

const _today = '2027-01-02';
const _yesterday = '2027-01-01';
const _waitingText = 'Your result is waiting to be sent';

/// The device's store, which can be made to hold the next saving of the waiting list.
class _HoldingStore extends SharedPreferencesStorePlatform {
  _HoldingStore(this.inner);

  final SharedPreferencesStorePlatform inner;
  Completer<void>? hold;
  bool _held = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final saved = await inner.setValue(valueType, key, value);
    if (hold != null && !_held && key.endsWith('social_unposted_results')) {
      _held = true;
      await hold!.future;
    }
    return saved;
  }

  @override
  Future<bool> remove(String key) => inner.remove(key);

  @override
  Future<bool> clear() => inner.clear();

  @override
  Future<Map<String, Object>> getAll() => inner.getAll();

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) =>
      inner.getAllWithParameters(parameters);
}

void main() {
  late GroupServer server;
  late GroupClient client;
  late SocialService service;

  SocialService serviceFor(GroupClient client) =>
      SocialService(client: client, firebaseInitializer: () async => true);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = GroupServer();
    client = GroupClient(server);
    service = serviceFor(client);
  });

  /// A player who has used Friends before and is in [groups].
  Future<void> friends([List<String> groups = const []]) async {
    (await SharedPreferences.getInstance()).setString('social_display_name', 'Alice');
    for (final id in groups) {
      server.groups.putIfAbsent(id, () => []).add('alice');
    }
    await service.ensureSignedIn();
  }

  UnpostedResult result({String date = _today, String lang = 'en'}) => UnpostedResult(
        date: date,
        outcome: 'win',
        guessesUsed: 3,
        par: 4,
        scoreVsPar: -1,
        lang: lang,
      );

  Future<void> finish({String date = _today, String lang = 'en'}) => service.finishGame(
        date: date,
        outcome: 'win',
        guessesUsed: 3,
        par: 4,
        scoreVsPar: -1,
        lang: lang,
      );

  Future<JoinCodeResult> join(String id, {String? today = _today}) =>
      service.joinByCode(code: id, displayName: 'Alice', today: () => today);

  Future<void> openFriends() async {
    await service.myGroups();
    await pumpEventQueue();
  }

  Future<Map<String, List<String>?>> waiting() async =>
      {for (final r in await UnpostedResults.load()) r.date: r.groups};

  Future<LeaderboardEntry> ownRow(String groupId, {String date = _today}) async =>
      (await service.leaderboardFor(groupId: groupId, date: date))
          .singleWhere((e) => e.uid == 'alice');

  group('joining or creating sends today\'s result', () {
    test('for a player who never used Friends, on creating', () async {
      await finish();
      expect(await waiting(), isEmpty, reason: 'nothing waits without Friends');
      await service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today);
      expect(server.posted, {'new/$_today'});
      expect(await waiting(), isEmpty);
    });

    test('on joining, and the group page shows it', () async {
      await finish();
      expect((await join('g1')).status, JoinCodeStatus.success);
      expect(server.results, {'g1/$_today/alice': 'win in 3 (en)'});
      final row = await ownRow('g1');
      expect((row.played, row.waiting), (true, false));
      expect(await waiting(), isEmpty);
    });

    test('to a second group the same day, without writing the first again', () async {
      await finish();
      await join('g1');
      await join('g2');
      await openFriends();
      expect(server.posted, {'g1/$_today', 'g2/$_today'});
      expect(server.writes, ['g1/$_today', 'g2/$_today']);
    });

    test('in the language finished first', () async {
      await finish(lang: 'hi-en');
      await finish();
      await join('g1');
      expect(server.results, {'g1/$_today/alice': 'win in 3 (hi-en)'});
    });

    test('to a group the player was already in, which changes nothing', () async {
      await friends(['g1']);
      await finish();
      expect((await join('g1')).alreadyMember, isTrue);
      expect(server.posted, {'g1/$_today'});
      expect(await waiting(), isEmpty);
    });

    test('after leaving the group and joining again', () async {
      await finish();
      await join('g1');
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.left);
      expect(server.results, isEmpty);
      await join('g1');
      expect(server.posted, {'g1/$_today'});
    });

    test('after "Delete my data", which keeps it with the solo game', () async {
      await friends(['g1']);
      await finish();
      expect((await service.deleteMyData()).isSuccess, isTrue);
      expect((await UnpostedResults.today())?.date, _today);
      await join('g2');
      expect(server.posted, {'g2/$_today'});
    });
  });

  group('and no other day\'s', () {
    test('not one finished yesterday', () async {
      await finish(date: _yesterday);
      await join('g1');
      await service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today);
      expect(server.writes, isEmpty);
    });

    test('not when the device date is judged wrong', () async {
      await finish();
      await join('g1', today: null);
      await service.createGroup(groupName: 'new', displayName: 'Alice', today: () => null);
      expect(server.writes, isEmpty);
    });

    test('an old result dropped for want of a group does not take today\'s place', () async {
      await friends();
      await UnpostedResults.keepToday(result());
      await UnpostedResults.add(result(date: _yesterday));
      await openFriends();
      expect((await UnpostedResults.today())?.date, _today);
    });

    test('the slot is the day last finished, even after a clock that was ahead', () async {
      await finish(date: '2027-03-01');
      await finish();
      await join('g1');
      expect(server.posted, {'g1/$_today'});
    });

    test('an older waiting result goes to the old group only', () async {
      await friends(['g1']);
      client.offline = true;
      await finish(date: _yesterday);
      client.offline = false;
      client.broken.add('g1');
      await join('g2');
      expect(await waiting(), {
        _yesterday: ['g1'],
      });
      client.broken.clear();
      await openFriends();
      expect(server.posted, {'g1/$_yesterday'});
      expect(await waiting(), isEmpty);
    });

    test('and the same on creating a group', () async {
      await friends(['g1']);
      client.broken.add('g1');
      await finish(date: _yesterday);
      client.broken.clear();
      await service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today);
      await openFriends();
      expect(server.posted, {'g1/$_yesterday'});
    });

    test('creating changes nothing if the groups cannot be read', () async {
      await friends(['g1']);
      client.offline = true;
      final created =
          await service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today);
      expect(created.status, CreateGroupStatus.offline);
      expect(server.groups.keys, isNot(contains('new')));
    });

    test('a result waiting while the player was in no group is never sent', () async {
      await friends();
      client.offline = true;
      await finish(date: _yesterday);
      client.offline = false;
      await join('g1');
      await openFriends();
      expect(server.writes, isEmpty);
      expect(await waiting(), isEmpty);
    });

    test('opening Friends with no group drops it too, keeping today\'s for a join', () async {
      await friends();
      client.offline = true;
      // Saved before today's result had a place of its own.
      await UnpostedResults.add(result(date: _yesterday));
      await UnpostedResults.add(result());
      client.offline = false;
      await openFriends();
      expect(await waiting(), isEmpty);
      await join('g1');
      expect(server.posted, {'g1/$_today'});
    });

    test('creating with no group keeps today\'s from the old list', () async {
      await friends();
      await UnpostedResults.add(result());
      await service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today);
      expect(server.posted, {'new/$_today'});
    });

    test('entries saved before there were targets go to the groups of now', () async {
      SharedPreferences.setMockInitialValues({
        'social_display_name': 'Alice',
        'social_unposted_results': jsonEncode([
          {
            'date': _yesterday,
            'outcome': 'win',
            'guessesUsed': 3,
            'par': 4,
            'scoreVsPar': -1,
            'lang': 'en',
          },
        ]),
      });
      await friends(['g1']);
      expect(await waiting(), {_yesterday: null});
      await join('g2');
      await openFriends();
      expect(server.posted, {'g1/$_yesterday'});
    });
  });

  group('a result that cannot be sent', () {
    test('at join leaves the join a success, says so on the own row, and goes later', () async {
      await finish();
      client.broken.add('g1');
      expect((await join('g1')).status, JoinCodeStatus.success);
      expect(await waiting(), {
        _today: ['g1'],
      });
      final rows = await service.leaderboardFor(groupId: 'g1', date: _today);
      final mine = rows.singleWhere((e) => e.uid == 'alice');
      expect((mine.played, mine.waiting), (false, true));
      expect(rows.singleWhere((e) => e.uid == 'bo').waiting, isFalse);
      expect(leaderboardRanks(rows), [null, null]);

      client.broken.clear();
      final row = await ownRow('g1');
      expect((row.played, row.waiting), (true, false));
      expect(await waiting(), isEmpty);
    });

    test('is marked only for its own day and group', () async {
      await friends(['g2']);
      await finish();
      client.broken.add('g1');
      await join('g1');
      expect((await ownRow('g1', date: _yesterday)).waiting, isFalse);
      expect((await ownRow('g2')).waiting, isFalse);
    });

    test('is not removed by a list of groups that could not be read', () async {
      await finish();
      client.broken.add('g1');
      await join('g1');
      client.offline = true;
      await openFriends();
      expect(await waiting(), {
        _today: ['g1'],
      });
    });

    test('forgets a group the player is no longer in, by the server\'s list', () async {
      await friends(['g1', 'g2']);
      client.broken.addAll(['g1', 'g2']);
      await finish();
      await openFriends();
      server.groups['g2']!.remove('alice'); // removed elsewhere
      server.writes.clear();
      await openFriends();
      expect(server.writes, ['g1/$_today'], reason: 'nothing is tried where not a member');
      expect(await waiting(), {
        _today: ['g1'],
      });
    });

    test('forgets a group on leaving it, and still goes to the others', () async {
      await friends(['g1', 'g2']);
      client.broken.addAll(['g1', 'g2']);
      await finish();
      await join('g1'); // already in it: both are now named
      expect((await waiting())[_today], unorderedEquals(['g1', 'g2']));
      await service.leaveGroup('g1');
      expect(await waiting(), {
        _today: ['g2'],
      });
      await service.leaveGroup('g2');
      expect(await waiting(), isEmpty);
    });

    testWidgets('within five seconds does not hold up the join', (tester) async {
      await tester.runAsync(finish);
      client.slowWrite = Completer<void>();
      JoinCodeResult? joined;
      unawaited(join('g1').then((r) => joined = r));
      await tester.pump(const Duration(seconds: 4));
      expect(joined, isNull, reason: 'the group page should already show it');
      await tester.pump(const Duration(seconds: 2));
      expect(joined?.status, JoinCodeStatus.success);

      client.slowWrite!.complete();
      await tester.pump();
      expect(server.posted, {'g1/$_today'});
      expect(await waiting(), isEmpty);
    });

    testWidgets('within five seconds does not hold up the group page either', (tester) async {
      await tester.runAsync(finish);
      client.broken.add('g1');
      await join('g1');
      client.slowWrite = Completer<void>();
      LeaderboardEntry? row;
      unawaited(ownRow('g1').then((r) => row = r));
      await tester.pump(const Duration(seconds: 6));
      expect(row?.waiting, isTrue);
      await tester.pump(const Duration(seconds: 30)); // let the write give up
    });

    testWidgets('is shown on the group page, which sends it on a pull', (tester) async {
      await finish();
      client.broken.add('g1');
      await join('g1');
      final group = (await client.getGroup('g1'))!;
      await tester.pumpWidget(MaterialApp(
        home: GroupLeaderboardScreen(group: group, date: _today, socialService: service),
      ));
      await tester.pumpAndSettle();
      expect(find.text(_waitingText), findsOneWidget);
      expect(find.text('Not played yet'), findsOneWidget); // Bo

      client.broken.clear();
      await tester.fling(find.text(_waitingText), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(find.text(_waitingText), findsNothing);
      expect(find.textContaining('Won in 3'), findsOneWidget);
    });
  });

  // A leave the device did not hear about, then the same group again.
  final unheard = <String, Future<void> Function()>{
    'a leave that got no answer': () async {
      client.leaveAnswer = TimeoutException(null);
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.noAnswer);
    },
    'a leave whose answer was lost': () async {
      client.leaveAnswer = StateError('deadline-exceeded');
      expect(await service.leaveGroup('g1'), LeaveGroupStatus.unconfirmed);
    },
    '"Delete my data" that stopped half way': () async {
      client.profileFails = true;
      expect((await service.deleteMyData()).isSuccess, isFalse);
    },
    'the app closed between the server\'s leave and the device\'s': () async {
      server.groups['g1']!.remove('alice');
    },
  };
  for (final MapEntry(key: name, value: leave) in unheard.entries) {
    test('after $name, joining again does not send the older day', () async {
      await friends(['g1']);
      client.broken.add('g1');
      await finish(date: _yesterday);
      expect(await waiting(), {
        _yesterday: ['g1'],
      });
      await leave();
      client.broken.clear();
      client.leaveAnswer = null;
      server.writes.clear();
      await join('g1');
      await openFriends();
      expect(server.writes, isEmpty);
      expect(await waiting(), isEmpty);
    });
  }

  test('and today\'s, dropped that way, still goes on joining again', () async {
    await friends(['g1']);
    client.broken.add('g1');
    await finish();
    server.groups['g1']!.remove('alice');
    client.broken.clear();
    await join('g1');
    expect(server.posted, {'g1/$_today'});
  });

  group('finished while a join or creation is in flight', () {
    test('an older day does not reach the new group', () async {
      await friends(['g1']);
      client.slowJoin = Completer<void>();
      final joining = join('g2');
      await pumpEventQueue();
      await service.keepResult(result(date: _yesterday));
      client.slowJoin!.complete();
      await joining;
      await openFriends();
      expect(server.posted, {'g1/$_yesterday'});
    });

    test('and today\'s does', () async {
      await friends(['g1']);
      client.slowJoin = Completer<void>();
      final joining = join('g2');
      await pumpEventQueue();
      await service.keepResult(result());
      client.slowJoin!.complete();
      await joining;
      await openFriends();
      expect(server.posted, {'g1/$_today', 'g2/$_today'});
    });

    for (final create in [false, true]) {
      final what = create ? 'creation' : 'join';
      final id = create ? 'new' : 'g2';
      Future<Object> change() => create
          ? service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today)
          : join('g2');

      test('nor while the server has the $what and has not answered', () async {
        await friends(['g1']);
        client.slowAnswer = Completer<void>();
        final changing = change();
        await pumpEventQueue();
        await service.keepResult(result(date: _yesterday));
        await openFriends(); // the list has the new group already
        expect(server.writes, isNot(contains('$id/$_yesterday')));
        client.slowAnswer!.complete();
        await changing;
        await openFriends();
        expect(server.posted, {'g1/$_yesterday'});
        expect(await waiting(), isEmpty);
      });
    }

    test('nor when the join got through and its answer was lost', () async {
      await friends(['g1']);
      client.slowJoin = Completer<void>();
      client.joinAnswer = StateError('deadline-exceeded');
      final joining = join('g2');
      await pumpEventQueue();
      await service.keepResult(result(date: _yesterday));
      client.slowJoin!.complete();
      expect((await joining).status, JoinCodeStatus.offline);
      await openFriends();
      expect(server.posted, {'g1/$_yesterday'});
    });
  });

  group('the join\'s send and leaving or deleting', () {
    for (final delete in [false, true]) {
      final what = delete ? '"Delete my data"' : 'leaving';
      test('$what waits for it', () async {
        await finish();
        client.slowWrite = Completer<void>();
        final joining = join('g1');
        await pumpEventQueue();
        expect(server.writes, ['g1/$_today']);
        var done = false;
        final Future<Object> removing = delete ? service.deleteMyData() : service.leaveGroup('g1');
        unawaited(removing.then((_) => done = true));
        await pumpEventQueue();
        expect(done, isFalse);
        client.slowWrite!.complete();
        await joining;
        await removing;
        expect(server.results, isEmpty);
        expect(await waiting(), isEmpty);
      });
    }

    testWidgets('"Delete my data" after the join stopped waiting still waits for its send', (
      tester,
    ) async {
      await tester.runAsync(finish);
      final store = _HoldingStore(SharedPreferencesStorePlatform.instance);
      SharedPreferencesStorePlatform.instance = store;
      store.hold = Completer<void>(); // holds the saving of the waiting entry
      JoinCodeResult? joined;
      unawaited(join('g1').then((r) => joined = r));
      await tester.pump(const Duration(seconds: 6));
      expect(joined?.status, JoinCodeStatus.success);
      DeleteMyDataResult? deleted;
      unawaited(service.deleteMyData().then((r) => deleted = r));
      await tester.pump();
      expect(deleted, isNull);
      store.hold!.complete();
      await tester.pump();
      expect(deleted?.isSuccess, isTrue);
      expect(server.writes, isEmpty);
      expect(await waiting(), isEmpty);
    });

    test('"Delete my data" asked during a join waits for it, then removes it all', () async {
      await finish();
      client.slowJoin = Completer<void>();
      final joining = join('g1');
      await pumpEventQueue();
      var done = false;
      final deleting = service.deleteMyData().then((r) {
        done = true;
        return r;
      });
      await pumpEventQueue();
      expect(done, isFalse);
      client.slowJoin!.complete();
      expect((await joining).status, JoinCodeStatus.success);
      expect((await deleting).isSuccess, isTrue);
      expect(server.groups['g1'], ['bo']);
      expect(server.results, isEmpty);
      expect(await waiting(), isEmpty);
      expect(await service.cachedDisplayName(), isNull);
    });
  });

  group('one change at a time', () {
    test('a second join reads its groups after the first has ended', () async {
      await finish();
      client.broken.add('g1');
      client.slowJoin = Completer<void>();
      final first = join('g1');
      await pumpEventQueue();
      final read = client.slowRead = Completer<void>(); // holds the second join's list
      final second = join('g2');
      await pumpEventQueue();
      client.slowJoin!.complete();
      await first;
      read.complete();
      await second;
      client.broken.clear();
      await openFriends();
      expect(server.posted, {'g1/$_today', 'g2/$_today'});
    });

    for (final create in [false, true]) {
      final what = create ? 'creation' : 'join';
      test('a $what asked during "Delete my data" comes after it, as a new one', () async {
        await friends(['g1']);
        await finish();
        client.slowLeave = Completer<void>();
        final deleting = service.deleteMyData();
        await pumpEventQueue();
        var done = false;
        final Future<Object> changing = create
            ? service.createGroup(groupName: 'new', displayName: 'Alice', today: () => _today)
            : join('g2');
        unawaited(changing.then((_) => done = true));
        await pumpEventQueue();
        expect(done, isFalse);
        client.slowLeave!.complete();
        expect((await deleting).isSuccess, isTrue);
        await changing;
        expect(server.posted, {'${create ? 'new' : 'g2'}/$_today'});
        expect(server.groups['g1'], ['bo']);
        expect(await service.cachedDisplayName(), 'Alice');
      });
    }

    test('one that fails does not stop the next', () async {
      await finish();
      client.joinAnswer = StateError('unavailable');
      final first = join('g1');
      final second = service.createGroup(groupName: 'new', displayName: 'Alice', today: () => null);
      expect((await first).status, JoinCodeStatus.offline);
      expect((await second).status, CreateGroupStatus.success);
    });

    testWidgets('one that never comes back holds the next for two minutes only', (tester) async {
      await tester.runAsync(() => friends(['g1']));
      client.slowLeave = Completer<void>();
      unawaited(service.deleteMyData());
      await tester.pump();
      JoinCodeResult? joined;
      unawaited(join('g2').then((r) => joined = r));
      await tester.pump(const Duration(seconds: 119));
      expect(joined, isNull);
      await tester.pump(const Duration(seconds: 2));
      // Released, and answered: refused, because that deletion is still not finished.
      expect(joined?.status, JoinCodeStatus.deletionUnfinished);
      client.slowLeave!.complete();
      await tester.pump();
    });

    for (final create in [false, true]) {
      final what = create ? 'creation' : 'join';
      test('a $what that crosses midnight does not send yesterday\'s result', () async {
        await finish();
        var day = _today;
        client.slowAnswer = Completer<void>();
        final Future<Object> changing = create
            ? service.createGroup(groupName: 'new', displayName: 'Alice', today: () => day)
            : service.joinByCode(code: 'g1', displayName: 'Alice', today: () => day);
        await pumpEventQueue();
        day = '2027-01-03';
        client.slowAnswer!.complete();
        await changing;
        expect(server.writes, isEmpty);
      });
    }
  });

  group('two sends at once', () {
    test('a join during a slow send keeps each day with its groups', () async {
      await friends(['g1']);
      client.offline = true;
      await finish(date: _yesterday);
      await finish();
      client.offline = false;
      client.slowWrite = Completer<void>();
      await service.myGroups(); // starts posting, and hangs
      await pumpEventQueue();
      final joining = join('g2');
      await pumpEventQueue();
      client.slowWrite!.complete();
      await joining;
      await pumpEventQueue();
      await openFriends();
      expect(server.posted, {'g1/$_yesterday', 'g1/$_today', 'g2/$_today'});
      expect(server.writes, isNot(contains('g2/$_yesterday')));
      expect(await waiting(), isEmpty);
    });

    test('a list read before a join does not drop the group joined', () async {
      await friends(['g1']);
      client.broken.addAll(['g1', 'g2']);
      await finish();
      await openFriends();
      client.slowRead = Completer<void>();
      final old = service.myGroups(); // its list has g1 only
      await pumpEventQueue();
      final read = client.slowRead!;
      client.slowRead = null;
      await join('g2');
      client.broken.remove('g1');
      read.complete();
      await old;
      await pumpEventQueue();
      expect(await waiting(), {
        _today: ['g2'],
      });
    });

    test('a target added while a result is on its way is not lost', () async {
      await friends(['g1']);
      client.slowWrite = Completer<void>();
      final finishing = finish();
      await pumpEventQueue();
      client.broken.add('g2');
      final slow = client.slowWrite!;
      client.slowWrite = null;
      await join('g2');
      slow.complete();
      await finishing;
      expect(await waiting(), {
        _today: ['g2'],
      });
    });
  });
}
