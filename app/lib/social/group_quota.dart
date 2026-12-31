/// Limits per account on friend groups. firestore.rules enforces them through `quota/{uid}`:
/// `groups` (the groups the account is in) and `created` (how many it has created).
library;

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;

/// MUST match the bound in firestore.rules.
const int kMaxGroupsPerAccount = 20;

/// Which limit a refused create or join ran into.
enum GroupLimit {
  /// Already in [kMaxGroupsPerAccount] groups.
  member,

  /// Already created [kMaxGroupsPerAccount] groups.
  created,
}

class GroupLimitException implements Exception {
  const GroupLimitException(this.limit);

  final GroupLimit limit;

  @override
  String toString() => 'GroupLimitException(${limit.name})';
}

/// Creates or joins the group [groupId], under rules with or without the limits.
///
/// [withQuota] writes the group and the quota document together; [withoutQuota] writes the group
/// alone, for rules that do not know the quota document. Only if both are refused is the quota read,
/// to tell a limit from any other refusal, which is rethrown unchanged.
///
/// A listed group the account is no longer in (not among [memberGroupIds]) still takes a place, so
/// one is removed with [forget] and the write tried again.
Future<void> addGroup({
  required String groupId,
  required bool creating,
  required Future<void> Function() withQuota,
  required Future<void> Function() withoutQuota,
  required Future<Map<String, dynamic>?> Function() readQuota,
  required Future<Set<String>> Function() memberGroupIds,
  required Future<void> Function(String groupId) forget,
}) async {
  try {
    return await withQuota();
  } on FirebaseException catch (e) {
    if (e.code != 'permission-denied') rethrow;
  }
  try {
    return await withoutQuota();
  } on FirebaseException catch (e) {
    if (e.code != 'permission-denied') rethrow;
    final Map<String, dynamic>? quota;
    try {
      quota = await readQuota();
    } catch (_) {
      throw e;
    }
    if (creating && (quota?['created'] as int? ?? 0) >= kMaxGroupsPerAccount) {
      throw const GroupLimitException(GroupLimit.created);
    }
    final listed = List<String>.from(quota?['groups'] as List? ?? []);
    if (listed.length < kMaxGroupsPerAccount || listed.contains(groupId)) rethrow;
    final mine = await memberGroupIds();
    final stale = listed.where((id) => !mine.contains(id));
    if (stale.isEmpty) throw const GroupLimitException(GroupLimit.member);
    await forget(stale.first);
    await withQuota();
  }
}
