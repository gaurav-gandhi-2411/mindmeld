/// A fake server for the leave-group tests.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/social/social_client.dart';
import 'package:mindmeld/social/social_models.dart';

class LeaveClient extends Fake implements SocialClient {
  /// Group id -> member uids.
  final groups = <String, List<String>>{
    'g1': ['me', 'bo'],
    'g2': ['me'],
  };
  final names = <String, String>{'g1': 'Crew', 'g2': 'Office'};
  final calls = <String>[];
  final posted = <String>[];

  bool offline = false;

  /// The server never gets the leave.
  bool leaveFails = false;

  /// The leave is sent and nothing comes back before the client stops waiting.
  bool noAnswer = false;

  /// The server does the leave, but its answer is lost.
  bool answerLost = false;

  /// The leaderboard cannot be read.
  bool resultsFail = false;

  /// If set, a leave or a write waits for it.
  Completer<void>? slowLeave;
  Completer<void>? slowWrite;

  /// If set, a read of the groups waits for it.
  Completer<void>? slowRead;

  @override
  String? get currentUid => 'me';

  @override
  Future<String> signInAnonymously() async => 'me';

  @override
  Future<List<SocialGroup>> myGroups(String uid) async {
    await slowRead?.future;
    if (offline) throw StateError('unavailable');
    calls.add('read');
    return [
      for (final e in groups.entries)
        if (e.value.contains(uid))
          SocialGroup(
            id: e.key,
            name: names[e.key]!,
            code: 'CODE23',
            createdBy: 'me',
            memberUids: [...e.value],
          ),
    ];
  }

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    calls.add('leave $groupId');
    await slowLeave?.future;
    if (leaveFails) throw StateError('unavailable');
    if (noAnswer) throw TimeoutException(null);
    posted.removeWhere((p) => p.startsWith('$groupId/'));
    groups[groupId]!.remove(uid);
    if (answerLost) throw StateError('deadline-exceeded');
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
    calls.add('write $groupId');
    await slowWrite?.future;
    posted.add('$groupId/$date');
  }

  @override
  Future<bool> hasResult({
    required String groupId,
    required String date,
    required String uid,
  }) async =>
      posted.contains('$groupId/$date');

  @override
  Future<SocialGroup?> getGroup(String groupId) async =>
      (await myGroups('me')).where((g) => g.id == groupId).firstOrNull;

  @override
  Future<Map<String, LeaderboardEntry>> fetchResults({
    required String groupId,
    required String date,
  }) async =>
      resultsFail ? throw StateError('unavailable') : {};

  @override
  Future<String?> getDisplayName(String uid) async => uid == 'me' ? 'Me' : 'Bo';

  Iterable<String> get writes => calls.where((c) => c != 'read');
}
