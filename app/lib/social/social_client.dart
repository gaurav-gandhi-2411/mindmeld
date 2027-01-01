/// Thin wrapper around the firebase_auth + cloud_firestore SDKs for the 6a
/// Social feature.
///
/// ## Architecture — thin client injection
///
/// Mirrors [AnalyticsClient] (firebase_exporter.dart): [SocialClient] is the abstract interface the
/// rest of the app depends on; [_LiveSocialClient] is the ONLY place
/// firebase_auth / cloud_firestore SDK calls live; tests inject a fake that
/// never touches a platform channel.
///
/// Firebase app initialisation is NOT this file's responsibility — callers
/// (see social_service.dart) must ensure `Firebase.initializeApp()` has run
/// before constructing [_LiveSocialClient]. This keeps Firebase entirely out
/// of solo/offline/signed-out play.
library;

import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'package:mindmeld/core/error_kind.dart';
import 'package:mindmeld/social/group_quota.dart';
import 'package:mindmeld/social/social_models.dart';

/// Alphabet for join codes — excludes visually-ambiguous characters
/// (0/O, 1/I/L) so codes are easy to read aloud/type from a WhatsApp share.
const String _kCodeAlphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
const int _kCodeLength = 6;
const int _kMaxCreateRetries = 5;

String _generateCode(Random random) {
  return List.generate(
    _kCodeLength,
    (_) => _kCodeAlphabet[random.nextInt(_kCodeAlphabet.length)],
  ).join();
}

/// Every date a result can be filed under: the first puzzle day up to the day after [now], which
/// covers players in time zones ahead of this device.
List<String> resultDates(DateTime now) {
  final last = DateTime.utc(now.year, now.month, now.day + 1);
  return [
    for (var d = DateTime.utc(2026, 6, 12); !d.isAfter(last); d = d.add(const Duration(days: 1)))
      d.toIso8601String().substring(0, 10),
  ];
}

/// The result dates each of the transactions for leaving a group deletes. A transaction holds 500
/// writes, and the last one, which also removes the membership, is the last list.
List<List<String>> leaveTransactions(List<String> dates) {
  const maxWrites = 500;
  final earlier = max(0, dates.length - (maxWrites - 1));
  return [
    for (var i = 0; i < earlier; i += maxWrites) dates.sublist(i, min(i + maxWrites, earlier)),
    dates.sublist(earlier),
  ];
}

/// Abstract interface for the Firestore/Auth operations 6a needs.
///
/// Tests inject a fake; production supplies [buildSocialClient].
abstract class SocialClient {
  /// Uid of the currently signed-in user, or null if never signed in.
  String? get currentUid;

  /// Silent anonymous sign-in. Idempotent — returns the existing uid if
  /// already signed in this session/device.
  Future<String> signInAnonymously();

  /// Create or update the caller's own profile display name.
  Future<void> setDisplayName({required String uid, required String displayName});

  /// Fetch a display name by uid, or null if no profile exists yet.
  Future<String?> getDisplayName(String uid);

  /// Create a group + its join code. Retries with a fresh code on collision.
  Future<SocialGroup> createGroup({required String uid, required String name});

  /// Resolve a join code to a groupId, or null if the code doesn't exist.
  Future<String?> resolveCode(String code);

  /// Fetch a single group by id, or null if it doesn't exist.
  Future<SocialGroup?> getGroup(String groupId);

  /// All groups the caller belongs to.
  Future<List<SocialGroup>> myGroups(String uid);

  /// Fetch a group the caller has not joined, using its invite [code].
  Future<SocialGroup?> previewGroup({
    required String groupId,
    required String uid,
    required String code,
  });

  /// Add uid to a group's memberUids, using its invite [code]. No-op if already a member.
  Future<void> joinGroup({
    required String groupId,
    required String uid,
    required String code,
  });

  /// Write today's result to one group. Create-only: callers must treat a
  /// permission-denied re-write (result already recorded) as a benign no-op.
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
  });

  /// Whether the server has a result from [uid] for that day. Throws if it cannot be reached.
  Future<bool> hasResult({required String groupId, required String date, required String uid});

  /// Fetch the day's PRESENT result docs for a group, keyed by uid.
  ///
  /// Absence of a uid from the returned map (for a uid in the group's
  /// memberUids) means that member has not played yet — callers must
  /// synthesize the "not played yet" row themselves; this method never
  /// fabricates one.
  Future<Map<String, LeaderboardEntry>> fetchResults({
    required String groupId,
    required String date,
  });

  // ---------------------------------------------------------------------
  // Data deletion (Play/GDPR) — see social_service.dart's deleteMyData().
  // ---------------------------------------------------------------------

  /// Delete the caller's own profile doc (`users/{uid}`).
  Future<void> deleteOwnProfile(String uid);

  /// Deletes every result [uid] has written in [groupId] and takes [uid] out of its `memberUids`,
  /// in one transaction: nothing is queued to happen later. [uid] must be a member.
  ///
  /// Throws if the server refuses or cannot be reached. A [TimeoutException] means the request is
  /// still out and may yet commit. Call again only after [myGroups] has shown [uid] is a member.
  Future<void> leaveGroup({required String groupId, required String uid});
}

/// Production [SocialClient] backed by real Firebase SDKs.
///
/// This is the ONLY place in the codebase that calls [FirebaseAuth] or
/// [FirebaseFirestore] methods. Tests never instantiate this class.
class _LiveSocialClient implements SocialClient {
  _LiveSocialClient({Random? random}) : _random = random ?? Random.secure();

  final Random _random;

  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  @override
  String? get currentUid => _auth.currentUser?.uid;

  @override
  Future<String> signInAnonymously() async {
    final existing = _auth.currentUser;
    if (existing != null) return existing.uid;
    final cred = await _auth.signInAnonymously();
    return cred.user!.uid;
  }

  @override
  Future<void> setDisplayName({required String uid, required String displayName}) async {
    final ref = _db.collection('users').doc(uid);
    final snap = await ref.get();
    if (!snap.exists) {
      await ref.set({
        'displayName': displayName,
        'createdAt': FieldValue.serverTimestamp(),
        'groupIds': <String>[],
      });
    } else {
      await ref.update({'displayName': displayName});
    }
  }

  @override
  Future<String?> getDisplayName(String uid) async {
    final snap = await _db.collection('users').doc(uid).get();
    if (!snap.exists) return null;
    return snap.data()?['displayName'] as String?;
  }

  @override
  Future<SocialGroup> createGroup({required String uid, required String name}) async {
    // Deliberately SEQUENTIAL, not a WriteBatch. The codes/{code} create
    // rule does a get() on groups/{groupId} to verify ownership, and that
    // get() does NOT see a sibling write from the same batch — Firestore
    // evaluates each batched write's rules against the state BEFORE the
    // batch, not the state it will have after. Batching these two writes
    // together made every single create fail with permission-denied (not
    // just code collisions) — confirmed against the emulator. Writing the
    // group first and awaiting it, then writing the code doc, is the
    // pattern that actually works against these rules (also emulator-verified
    // — see firebase-tests/rules.test.js).
    FirebaseException? lastCodeError;
    for (var attempt = 0; attempt < _kMaxCreateRetries; attempt++) {
      final code = _generateCode(_random);
      final groupRef = _db.collection('groups').doc();

      // Group write: any failure here is a real error (bad data, auth, a limit),
      // never a code collision, so it propagates immediately — no retry.
      debugPrint('SocialClient: group write starting…');
      await _addGroup(
        uid: uid,
        groupId: groupRef.id,
        creating: true,
        writes: (batch) => batch.set(groupRef, {
          'name': name,
          'code': code,
          'createdBy': uid,
          'memberUids': [uid],
          'createdAt': FieldValue.serverTimestamp(),
        }),
      );
      debugPrint('SocialClient: group write done.');

      try {
        debugPrint('SocialClient: invite code write starting…');
        await _db.collection('codes').doc(code).set({'groupId': groupRef.id});
        debugPrint('SocialClient: invite code write done.');
        return SocialGroup(
          id: groupRef.id,
          name: name,
          code: code,
          createdBy: uid,
          memberUids: [uid],
        );
      } on FirebaseException catch (e) {
        debugPrint('SocialClient: invite code write FAILED: ${errorKind(e)}');
        // Collision on `code` (codes/{code} already exists -> `update` rule
        // denies it) — retry with a fresh group + code. Any other failure
        // propagates. The orphaned group from this attempt is harmless: with
        // no codes/{code} doc pointing at it, nobody can join it but its
        // creator, whose own group list still lists it (rare — 31^6 codespace).
        if (e.code != 'permission-denied') rethrow;
        lastCodeError = e;
      }
    }
    throw lastCodeError ?? StateError('createGroup: exhausted retries');
  }

  @override
  Future<String?> resolveCode(String code) async {
    final snap = await _db.collection('codes').doc(code.toUpperCase()).get();
    if (!snap.exists) return null;
    return snap.data()?['groupId'] as String?;
  }

  @override
  Future<SocialGroup?> getGroup(String groupId) async {
    final snap = await _db.collection('groups').doc(groupId).get();
    return _groupFromSnap(snap);
  }

  @override
  Future<List<SocialGroup>> myGroups(String uid) async {
    final query = await _db
        .collection('groups')
        .where('memberUids', arrayContains: uid)
        // Offline, a default get() answers from an empty cache, and "Delete my data" would then
        // skip every group and still report success.
        .get(const GetOptions(source: Source.server));
    return query.docs
        .map(_groupFromSnap)
        .whereType<SocialGroup>()
        .toList();
  }

  @override
  Future<SocialGroup?> previewGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    final proof = _inviteProof(groupId, uid);
    await proof.set({'code': code});
    try {
      return await getGroup(groupId);
    } finally {
      // Best effort: a leftover proof is harmless and must not fail the preview.
      try {
        await proof.delete();
      } catch (e) {
        debugPrint('SocialClient: could not remove the invite proof: ${errorKind(e)}');
      }
    }
  }

  @override
  Future<void> joinGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async {
    final groupRef = _db.collection('groups').doc(groupId);
    final proof = _inviteProof(groupId, uid);
    // firestore.rules only accepts this write when [code] belongs to the group, and only lets
    // someone who made it read or join the group.
    await proof.set({'code': code});
    final snap = await groupRef.get();
    if (!snap.exists) {
      throw StateError('joinGroup: group $groupId does not exist');
    }
    final members = List<String>.from(snap.data()!['memberUids'] as List? ?? []);
    if (members.contains(uid)) {
      await proof.delete();
      return; // already a member — idempotent no-op.
    }

    // One batch, so joining always clears the proof too.
    try {
      await _addGroup(
        uid: uid,
        groupId: groupId,
        creating: false,
        writes: (batch) => batch
          ..update(groupRef, {
            'memberUids': FieldValue.arrayUnion([uid]),
          })
          ..delete(proof),
      );
    } on GroupLimitException {
      await proof.delete().catchError((Object _) {}); // the refused batch did not.
      rethrow;
    }
    // Best-effort convenience index on the user's own profile; not the
    // source of truth for membership (that's groups/{id}.memberUids).
    await _db.collection('users').doc(uid).set(
      {'groupIds': FieldValue.arrayUnion([groupId])},
      SetOptions(merge: true),
    );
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
    final ref = _db
        .collection('groups')
        .doc(groupId)
        .collection('days')
        .doc(date)
        .collection('results')
        .doc(uid);
    await ref.set({
      'uid': uid,
      'displayName': displayName,
      'outcome': outcome,
      'guessesUsed': guessesUsed,
      'par': par,
      'scoreVsPar': scoreVsPar,
      'lang': lang,
      'finishedAt': FieldValue.serverTimestamp(),
    });
  }

  @override
  Future<bool> hasResult({
    required String groupId,
    required String date,
    required String uid,
  }) async {
    final snap = await _db
        .doc('groups/$groupId/days/$date/results/$uid')
        .get(const GetOptions(source: Source.server));
    // A write this browser has queued but not sent also "exists".
    return snap.exists && !snap.metadata.hasPendingWrites;
  }

  @override
  Future<Map<String, LeaderboardEntry>> fetchResults({
    required String groupId,
    required String date,
  }) async {
    final query = await _db
        .collection('groups')
        .doc(groupId)
        .collection('days')
        .doc(date)
        .collection('results')
        .get();

    final out = <String, LeaderboardEntry>{};
    for (final doc in query.docs) {
      final data = doc.data();
      final ts = data['finishedAt'];
      out[doc.id] = LeaderboardEntry(
        uid: data['uid'] as String,
        displayName: data['displayName'] as String,
        played: true,
        outcome: data['outcome'] as String?,
        guessesUsed: data['guessesUsed'] as int?,
        par: data['par'] as int?,
        scoreVsPar: data['scoreVsPar'] as int?,
        lang: data['lang'] as String?,
        finishedAt: ts is Timestamp ? ts.toDate() : null,
      );
    }
    return out;
  }

  @override
  Future<void> deleteOwnProfile(String uid) async {
    await _db.collection('users').doc(uid).delete();
  }

  @override
  Future<void> leaveGroup({required String groupId, required String uid}) async {
    final group = _db.collection('groups').doc(groupId);
    // By exact path, not by query: firestore.rules lets a player delete their own result, but
    // denies a collection-group query over `results`. Deleting a missing document is a no-op.
    final chunks = leaveTransactions(resultDates(DateTime.now()));
    for (final dates in chunks) {
      // A transaction, not a batch: a batch written while the connection is down is sent when it
      // returns, long after the player was told it failed. One attempt, so nothing is re-sent.
      // Waiting is limited here, not by `timeout:`, because on web the plugin's own limit does not
      // arrive as a TimeoutException. Neither limit stops a request already sent from committing.
      await _db
          .runTransaction(
            (transaction) async {
              for (final date in dates) {
                transaction.delete(
                  group.collection('days').doc(date).collection('results').doc(uid),
                );
              }
              if (identical(dates, chunks.last)) {
                transaction.update(group, {
                  'memberUids': FieldValue.arrayRemove([uid]),
                });
              }
            },
            maxAttempts: 1,
            timeout: const Duration(minutes: 10),
          )
          .timeout(const Duration(seconds: 20));
    }
    // Separate and best effort: leaving must work with no quota document, or under rules that do
    // not know it. A place left behind is freed later (see addGroup).
    Future<void> bestEffort(Future<void> write) =>
        write.timeout(const Duration(seconds: 5)).catchError((Object e) {
          debugPrint('SocialClient: could not update the group list: ${errorKind(e)}');
        });
    await Future.wait([
      bestEffort(_forgetGroup(uid, groupId)),
      bestEffort(_db.collection('users').doc(uid).update({
        'groupIds': FieldValue.arrayRemove([groupId]),
      })),
    ]);
  }

  /// Commits [writes], which make [uid] a member of [groupId], within the limits per account.
  Future<void> _addGroup({
    required String uid,
    required String groupId,
    required bool creating,
    required void Function(WriteBatch batch) writes,
  }) {
    Future<void> commit({required bool withQuota}) {
      final batch = _db.batch();
      writes(batch);
      if (withQuota) {
        batch.set(
          _quota(uid),
          {
            'groups': FieldValue.arrayUnion([groupId]),
            'created': FieldValue.increment(creating ? 1 : 0),
          },
          SetOptions(merge: true),
        );
      }
      return batch.commit();
    }

    return addGroup(
      groupId: groupId,
      creating: creating,
      withQuota: () => commit(withQuota: true),
      withoutQuota: () => commit(withQuota: false),
      readQuota: () async => (await _quota(uid).get(const GetOptions(source: Source.server))).data(),
      memberGroupIds: () async => {for (final group in await myGroups(uid)) group.id},
      forget: (id) => _forgetGroup(uid, id),
    );
  }

  Future<void> _forgetGroup(String uid, String groupId) => _quota(uid).update({
        'groups': FieldValue.arrayRemove([groupId]),
      });

  DocumentReference<Map<String, dynamic>> _quota(String uid) => _db.collection('quota').doc(uid);

  DocumentReference<Map<String, dynamic>> _inviteProof(String groupId, String uid) =>
      _db.collection('groups').doc(groupId).collection('joins').doc(uid);

  SocialGroup? _groupFromSnap(DocumentSnapshot<Map<String, dynamic>> snap) {
    if (!snap.exists) return null;
    final data = snap.data()!;
    return SocialGroup(
      id: snap.id,
      name: data['name'] as String,
      code: data['code'] as String,
      createdBy: data['createdBy'] as String,
      memberUids: List<String>.from(data['memberUids'] as List? ?? []),
    );
  }
}

/// Production [SocialClient] singleton.
///
/// Callers must ensure `Firebase.initializeApp()` has already run before
/// touching this (see social_service.dart's lazy-init guard).
final SocialClient defaultSocialClient = _LiveSocialClient();
