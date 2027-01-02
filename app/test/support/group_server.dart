/// A fake server with several groups, for the tests of results sent on joining.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/social/social_client.dart';
import 'package:mindmeld/social/social_models.dart';

class GroupServer {
  /// Group id -> member uids. The invite code of `g1` is `G1`.
  final groups = <String, List<String>>{
    'g1': ['bo'],
    'g2': ['bo'],
  };

  /// `group/date/uid` -> the stored result.
  final results = <String, String>{};

  /// Every write that was tried, as `group/date`.
  final writes = <String>[];

  /// Alice's results only, as `group/date`.
  Set<String> get posted => {
        for (final key in results.keys) key.substring(0, key.lastIndexOf('/')),
      };
}

class GroupClient extends Fake implements SocialClient {
  GroupClient(this.server);

  final GroupServer server;

  /// Groups whose writes fail, as on a dropped connection.
  final broken = <String>{};
  bool offline = false;

  /// If set, the call waits for it. A list is taken when asked for, not when it arrives.
  Completer<void>? slowWrite;
  Completer<void>? slowRead;
  Completer<void>? slowJoin;

  /// The server has the join or the new group, and its answer waits.
  Completer<void>? slowAnswer;
  Completer<void>? slowLeave;

  /// The server does the join or the leave, and this is thrown instead of its answer.
  Object? joinAnswer;
  Object? leaveAnswer;
  bool profileFails = false;

  @override
  String? get currentUid => 'alice';

  @override
  Future<String> signInAnonymously() async => 'alice';

  @override
  Future<void> setDisplayName({required String uid, required String displayName}) async {}

  @override
  Future<String?> getDisplayName(String uid) async => uid == 'alice' ? 'Alice' : 'Bo';

  SocialGroup _group(String id) => SocialGroup(
        id: id,
        name: id,
        code: id.toUpperCase(),
        createdBy: 'bo',
        memberUids: [...server.groups[id]!],
      );

  @override
  Future<String?> resolveCode(String code) async => code.toLowerCase();

  @override
  Future<SocialGroup?> getGroup(String groupId) async => _group(groupId);

  @override
  Future<SocialGroup?> previewGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async =>
      _group(groupId);

  @override
  Future<List<SocialGroup>> myGroups(String uid) async {
    if (offline) throw StateError('unavailable');
    final mine = [
      for (final id in server.groups.keys)
        if (server.groups[id]!.contains(uid)) _group(id),
    ];
    await slowRead?.future;
    return mine;
  }

  @override
  Future<SocialGroup> createGroup({required String uid, required String name}) async {
    server.groups[name] = [uid];
    await slowAnswer?.future;
    return _group(name);
  }

  @override
  Future<void> joinGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    await slowJoin?.future;
    if (!server.groups[groupId]!.contains(uid)) server.groups[groupId]!.add(uid);
    await slowAnswer?.future;
    if (joinAnswer != null) throw joinAnswer!;
  }

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    await slowLeave?.future;
    server.results.removeWhere((key, _) => key.startsWith('$groupId/'));
    server.groups[groupId]!.remove(uid);
    if (leaveAnswer != null) throw leaveAnswer!;
  }

  @override
  Future<void> deleteOwnProfile(String uid) async {
    if (profileFails) throw StateError('unavailable');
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
    server.writes.add('$groupId/$date');
    await slowWrite?.future;
    if (offline || broken.contains(groupId)) throw StateError('unavailable');
    if (!server.groups[groupId]!.contains(uid)) throw StateError('permission-denied');
    final key = '$groupId/$date/$uid';
    if (server.results.containsKey(key)) throw StateError('permission-denied');
    server.results[key] = '$outcome in $guessesUsed ($lang)';
  }

  @override
  Future<bool> hasResult({
    required String groupId,
    required String date,
    required String uid,
  }) async {
    if (offline || broken.contains(groupId)) throw StateError('unavailable');
    if (!server.groups[groupId]!.contains(uid)) throw StateError('permission-denied');
    return server.results.containsKey('$groupId/$date/$uid');
  }

  @override
  Future<Map<String, LeaderboardEntry>> fetchResults({
    required String groupId,
    required String date,
  }) async =>
      {
        for (final uid in server.groups[groupId]!)
          if (server.results.containsKey('$groupId/$date/$uid'))
            uid: LeaderboardEntry(
              uid: uid,
              displayName: 'Alice',
              played: true,
              outcome: 'win',
              guessesUsed: 3,
              scoreVsPar: -1,
              lang: 'en',
            ),
      };
}
