/// Orchestration layer for the 6a Social feature.
///
/// ## Degradation guarantee
///
/// Firebase (Auth + Firestore) is touched ONLY when the player takes an
/// explicit social action (create group, join group, or finishing a puzzle
/// while already having a social identity) — never on app boot, and never
/// for a player who has never used social features. This is enforced by
/// [_defaultFirebaseInitializer] checking [Firebase.apps] (a getter that is
/// always safe to call, even before any app is initialised) before ANY
/// firebase_auth/cloud_firestore call.
///
/// Every method here catches its own failures (offline, misconfigured web
/// options, permission-denied races) and degrades gracefully — solo play
/// must never be blocked or crashed by a social-feature error.
///
/// All logging in this file uses [debugPrint], never `dart:developer`'s
/// `log()` — the latter compiles to a no-op in Flutter's release/product
/// web builds, which is exactly why the 2026-07-07 live hang produced zero
/// console output despite every failure path being "logged."
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb, visibleForTesting;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mindmeld/analytics/app_check_init.dart';
import 'package:mindmeld/analytics/firebase_web_options.dart';
import 'package:mindmeld/social/firebase_loader.dart';
import 'package:mindmeld/social/group_quota.dart';
import 'package:mindmeld/social/moderation_blocklist.dart' show isBlockedName;
import 'package:mindmeld/social/name_sanitizer.dart';
import 'package:mindmeld/social/social_client.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/unposted_results.dart';

export 'package:mindmeld/social/name_sanitizer.dart' show NameRejectionReason, NameSanitizeResult;

/// What the player reads when a limit per account stops a create or a join.
const String kGroupLimitMessage =
    "You're in $kMaxGroupsPerAccount groups, the most one account can join.";
const String kCreatedLimitMessage =
    'You have created $kMaxGroupsPerAccount groups, the most one account can create.';

const String _kDisplayNamePrefsKey = 'social_display_name';

/// Written by notification_service.dart on opt-in and kept (as false) after opt-out. Its presence
/// means a `users/{uid}` doc may hold reminder fields, even with no display name.
const String _kReminderPrefsKey = 'notif_granted';
const String _kReminderLangPrefsKey = 'notif_lang';

/// Max length for a display name — MUST match firestore.rules'
/// `isValidDisplayName()` bound (1-40 chars).
const int kDisplayNameMaxLength = 40;

/// Max length for a group name — MUST match firestore.rules' group-create
/// rule bound (1-60 chars).
const int kGroupNameMaxLength = 60;

/// Sanitize + moderate a raw display/group name: strips control/zero-width/
/// bidi characters, enforces [maxLength], then checks the profanity/
/// reserved-word blocklist (with homoglyph folding — see
/// `name_sanitizer.dart` and `moderation_blocklist.dart`).
///
/// Public so UI callers (see `display_name_dialog.dart`) can pre-validate
/// and re-prompt with immediate inline feedback. [setDisplayName] and
/// [SocialService.createGroup] run this SAME check again at the actual
/// write choke point — this function is a UX convenience, not a substitute
/// for that enforcement (a caller could skip it entirely and the service
/// would still reject an invalid name).
NameSanitizeResult validateName(String raw, {required int maxLength}) {
  final sanitized = sanitizeName(raw, maxLength: maxLength);
  if (!sanitized.isOk) return sanitized;
  if (isBlockedName(sanitized.cleaned!)) {
    return const NameSanitizeResult.rejected(NameRejectionReason.blocked);
  }
  return sanitized;
}

/// Hard ceiling on every individual Firebase/Firestore call made from this
/// service. Without this, a stuck platform-channel/JS-interop promise (a
/// known failure mode for firebase_auth on web) hangs forever with no
/// feedback — every social action must eventually resolve, one way or another.
const Duration _kSocialOpTimeout = Duration(seconds: 20);

/// Outcome of a join-by-code attempt.
enum JoinCodeStatus {
  /// Joined (or was already a member of) the group.
  success,

  /// The code does not resolve to any group.
  codeNotFound,

  /// Could not reach Firebase (offline / misconfigured) — degrade gently.
  offline,

  /// The display name failed sanitization/moderation (see [validateName]).
  rejectedName,

  /// The account is in as many groups as it can be.
  tooManyGroups,
}

class JoinCodeResult {
  const JoinCodeResult({required this.status, this.group, this.alreadyMember = false});

  final JoinCodeStatus status;
  final SocialGroup? group;
  final bool alreadyMember;

  /// What to tell the player after a successful join.
  String get joinedMessage =>
      alreadyMember ? 'You\'re already in "${group!.name}".' : 'You joined "${group!.name}".';
}

/// Outcome of a display-name write (see [SocialService.setDisplayName]).
enum SetDisplayNameStatus {
  /// Saved both locally and to the profile doc.
  success,

  /// Failed sanitization/moderation (see [validateName]) — never reached
  /// the network.
  rejectedName,

  /// Could not reach Firebase (offline / misconfigured) — degrade gently.
  offline,
}

class SetDisplayNameResult {
  const SetDisplayNameResult(this.status);

  final SetDisplayNameStatus status;

  bool get isSuccess => status == SetDisplayNameStatus.success;
}

/// Outcome of a create-group attempt (see [SocialService.createGroup]).
enum CreateGroupStatus {
  /// Created successfully.
  success,

  /// The group name or display name failed sanitization/moderation (see
  /// [validateName]).
  rejectedName,

  /// Could not reach Firebase (offline / misconfigured) — degrade gently.
  offline,

  /// The account is in as many groups as it can be.
  tooManyGroups,

  /// The account has created as many groups as it can.
  tooManyCreated,
}

class CreateGroupResult {
  const CreateGroupResult({required this.status, this.group});

  final CreateGroupStatus status;
  final SocialGroup? group;
}

/// Outcome of leaving a group (see [SocialService.leaveGroup]).
enum LeaveGroupStatus {
  left,

  /// The request was sent and nothing has come back: it can still take effect later.
  noAnswer,

  /// Failed, or the answer was lost.
  unconfirmed,
}

/// Outcome of a "delete my data" attempt (see [SocialService.deleteMyData]).
enum DeleteMyDataStatus {
  /// Deleted (see [SocialService.deleteMyData]'s doc comment for exactly
  /// what "deleted" covers).
  success,

  /// There was no local identity to delete in the first place — a no-op.
  notSignedIn,

  /// Could not reach Firebase (offline / misconfigured) — degrade gently;
  /// nothing was partially deleted in a way the UI needs to reconcile
  /// (each step is itself idempotent/retry-safe).
  offline,
}

class DeleteMyDataResult {
  const DeleteMyDataResult(this.status);

  final DeleteMyDataStatus status;

  bool get isSuccess => status == DeleteMyDataStatus.success;
}

/// High-level social operations used by the UI layer.
///
/// Construct via [buildSocialService] rather than directly.
class SocialService {
  SocialService({
    SocialClient? client,
    Future<bool> Function()? firebaseInitializer,
    DateTime Function()? now,
  })  : _client = client ?? defaultSocialClient,
        _now = now ?? DateTime.now,
        _firebase = firebaseInitializer == null ? _sharedFirebase : _loader(firebaseInitializer);

  final SocialClient _client;

  /// The clock that says which day is today.
  final DateTime Function() _now;

  /// Shared by every instance, because screens build their own [SocialService]. Tests pass a
  /// `firebaseInitializer` to avoid the real firebase_core platform channel.
  final FirebaseLoader _firebase;

  @visibleForTesting
  FirebaseLoader get firebaseLoader => _firebase;

  static final FirebaseLoader _sharedFirebase = _loader(_defaultFirebaseInitializer);

  static FirebaseLoader _loader(Future<bool> Function() start) => FirebaseLoader(
        start: start,
        alreadyStarted: () => Firebase.apps.isNotEmpty,
        timeout: _kSocialOpTimeout,
      );

  // ---------------------------------------------------------------------------
  // Firebase lazy-init + sign-in
  // ---------------------------------------------------------------------------

  /// True if Firebase has been initialised AND the player already has an
  /// anonymous identity — checkable with zero network calls. Use this to
  /// decide whether to show the "gentle connect" state vs. live social UI.
  ///
  /// Found live 2026-07-07: many call sites build a FRESH [SocialService] (the win/loss handlers in
  /// main.dart, the "Challenge your group" button). When readiness was kept per instance, those
  /// never wrote a result and showed a false "Connect to play with friends". So it comes from the
  /// shared [FirebaseLoader]. It is false while Firebase is still loading: use [resumeIdentity] to
  /// wait for that.
  bool get hasLocalIdentity => _firebase.isReady && _client.currentUid != null;

  /// True if Firebase has ALREADY been initialised by some other explicit
  /// action — zero network calls, and critically, never triggers
  /// initialisation itself. Same local-only re-derivation as
  /// [hasLocalIdentity] (see its doc comment), extracted as its own getter
  /// for 6b: [NotificationService.currentPermission] is reachable from
  /// `initState` of screens main.dart mounts eagerly via `IndexedStack`
  /// (Settings — always; the win/loss opt-in card — on every win/loss), so
  /// it must be able to answer honestly WITHOUT provisioning Firebase for a
  /// player who has touched neither Social nor Notifications yet. Contrast
  /// with [ensureFirebaseReady], which DOES trigger initialisation — correct
  /// for [ensureSignedIn] and [NotificationService.optIn], both only ever
  /// called after an explicit user action.
  bool get isFirebaseReadyLocally => _firebase.isReady;

  /// Starts Firebase for a player who has used Friends before, and says whether they are signed in.
  ///
  /// Firebase does not load with the page, so after a reload [hasLocalIdentity] is false even for a
  /// group member. The saved display name marks such a player; anyone else never triggers a load.
  Future<bool> resumeIdentity() async {
    if (hasLocalIdentity) return true;
    if (await cachedDisplayName() == null) return false;
    return await ensureFirebaseReady() && hasLocalIdentity;
  }

  /// The signed-in uid, or null if there's no local identity yet. Used by UI
  /// to highlight "your" row in a leaderboard.
  String? get selfUidOrNull => hasLocalIdentity ? _client.currentUid : null;

  /// Guards [_applyFirestoreWebSettings] to exactly one call, ever — Firestore
  /// throws if `.settings =` is set after any other Firestore method has
  /// already run, so this must fire before the very first Firestore call
  /// regardless of WHICH code path initialised the Firebase app.
  static bool _firestoreSettingsApplied = false;

  /// Forces the web Firestore client onto long-polling instead of the
  /// default WebChannel streaming transport.
  ///
  /// Root-caused 2026-07-07: creating a group hung indefinitely live on
  /// playmindmeld.vercel.app with zero visible error, while every equivalent
  /// emulator test passed — the emulator doesn't reproduce real-network
  /// transport behavior. WebChannel streaming is known to stall silently
  /// behind some proxies/networks/browser configurations, and unlike a
  /// clean rejection, a stalled stream never fires the `.timeout()` guards
  /// added earlier in this file in a way the user could see quickly (the
  /// underlying request just never completes). `autoDetectLongPolling` asks
  /// the SDK to probe once and use long-polling only if the environment
  /// actually needs it, so this is not a blanket performance regression.
  static void _applyFirestoreWebSettings() {
    if (_firestoreSettingsApplied || !kIsWeb) return;
    _firestoreSettingsApplied = true;
    FirebaseFirestore.instance.settings = const Settings(
      webExperimentalAutoDetectLongPolling: true,
    );
    debugPrint('SocialService: applied webExperimentalAutoDetectLongPolling=true');
  }

  static Future<bool> _defaultFirebaseInitializer() async {
    if (Firebase.apps.isNotEmpty) {
      _applyFirestoreWebSettings();
      await ensureAppCheckActivated();
      return true;
    }
    final webConfigReady = !kIsWeb || firebaseWebOptions.apiKey != 'PLACEHOLDER';
    if (!webConfigReady) return false;
    try {
      debugPrint('SocialService: [1/4] Firebase.initializeApp() starting…');
      await Firebase.initializeApp(options: kIsWeb ? firebaseWebOptions : null);
      debugPrint('SocialService: [1/4] Firebase.initializeApp() done.');
      _applyFirestoreWebSettings();
      await ensureAppCheckActivated();
      return true;
    } catch (e) {
      debugPrint('SocialService: [1/4] Firebase.initializeApp() FAILED: $e');
      return false;
    }
  }

  /// Ensure `Firebase.initializeApp()` has run — WITHOUT signing in.
  ///
  /// Added for 6b: [NotificationClient.currentPermission] (checking browser
  /// notification permission status) needs a live [FirebaseApp] to resolve
  /// `FirebaseMessaging.instance` against, but must NOT force an anonymous
  /// sign-in just to read local status — that would make merely opening the
  /// Settings tab (mounted eagerly by main.dart's `IndexedStack`, well before
  /// any explicit social/notification action) silently provision an identity
  /// for every visitor, violating the "Firebase touched only on explicit
  /// action" invariant far more than the bug this fixes. Returns false on any
  /// failure (offline, misconfigured, timed out) — never throws. Safe to call
  /// from several [SocialService]/[NotificationService] instances at once: they
  /// share one [FirebaseLoader].
  Future<bool> ensureFirebaseReady() => _firebase.load();

  /// Silently provision (or resume) an anonymous identity. Returns null on
  /// any failure (offline, misconfigured, timed out) — never throws.
  Future<String?> ensureSignedIn() async {
    if (!await ensureFirebaseReady()) return null;
    try {
      debugPrint('SocialService: [2/4] signInAnonymously() starting…');
      final uid = await _client.signInAnonymously().timeout(_kSocialOpTimeout);
      debugPrint('SocialService: [2/4] signInAnonymously() done (uid=$uid).');
      return uid;
    } catch (e) {
      debugPrint('SocialService: [2/4] signInAnonymously() FAILED: $e');
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Display name
  // ---------------------------------------------------------------------------

  /// Locally-cached display name (no network). Null if never set.
  Future<String?> cachedDisplayName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDisplayNamePrefsKey);
  }

  /// Set/update the display name both locally and on the user's profile doc.
  ///
  /// Must be called after [ensureSignedIn] has produced a uid. Sanitizes and
  /// moderates [displayName] first (see [validateName]) — a name that fails
  /// that check is rejected WITHOUT ever reaching the client/network, and
  /// never cached locally either.
  Future<SetDisplayNameResult> setDisplayName(String uid, String displayName) async {
    final validated = validateName(displayName, maxLength: kDisplayNameMaxLength);
    if (!validated.isOk) {
      return const SetDisplayNameResult(SetDisplayNameStatus.rejectedName);
    }
    final cleaned = validated.cleaned!;
    try {
      debugPrint('SocialService: [3/4] users/$uid write starting…');
      await _client.setDisplayName(uid: uid, displayName: cleaned).timeout(_kSocialOpTimeout);
      debugPrint('SocialService: [3/4] users/$uid write done.');
    } catch (e) {
      debugPrint('SocialService: [3/4] users/$uid write FAILED: $e');
      return const SetDisplayNameResult(SetDisplayNameStatus.offline);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDisplayNamePrefsKey, cleaned);
    return const SetDisplayNameResult(SetDisplayNameStatus.success);
  }

  // ---------------------------------------------------------------------------
  // Groups
  // ---------------------------------------------------------------------------

  /// Create a group. Provisions anonymous auth + profile if needed.
  ///
  /// Sanitizes and moderates [groupName] first (see [validateName]) —
  /// rejected WITHOUT ever reaching the network. [displayName] gets the same
  /// treatment via [setDisplayName].
  Future<CreateGroupResult> createGroup({
    required String groupName,
    required String displayName,
  }) async {
    final validatedGroupName = validateName(groupName, maxLength: kGroupNameMaxLength);
    if (!validatedGroupName.isOk) {
      return const CreateGroupResult(status: CreateGroupStatus.rejectedName);
    }
    final uid = await ensureSignedIn();
    if (uid == null) return const CreateGroupResult(status: CreateGroupStatus.offline);
    final nameResult = await setDisplayName(uid, displayName);
    switch (nameResult.status) {
      case SetDisplayNameStatus.rejectedName:
        return const CreateGroupResult(status: CreateGroupStatus.rejectedName);
      case SetDisplayNameStatus.offline:
        return const CreateGroupResult(status: CreateGroupStatus.offline);
      case SetDisplayNameStatus.success:
        break;
    }
    try {
      debugPrint('SocialService: [4/4] groups/{id} + codes/{code} write starting…');
      final mine = await _client.myGroups(uid).timeout(_kSocialOpTimeout);
      await _beforeNewGroup(mine);
      final group = await _client
          .createGroup(uid: uid, name: validatedGroupName.cleaned!)
          .timeout(_kSocialOpTimeout);
      // Awaited, so that the group page already has today's result.
      await _postUnposted([...mine, group]);
      debugPrint('SocialService: [4/4] group created (id=${group.id}, code=${group.code}).');
      return CreateGroupResult(status: CreateGroupStatus.success, group: group);
    } on GroupLimitException catch (e) {
      return CreateGroupResult(
        status: e.limit == GroupLimit.created
            ? CreateGroupStatus.tooManyCreated
            : CreateGroupStatus.tooManyGroups,
      );
    } catch (e) {
      debugPrint('SocialService: [4/4] createGroup FAILED: $e');
      return const CreateGroupResult(status: CreateGroupStatus.offline);
    }
  }

  /// Resolve a join code to its group WITHOUT joining — used by the deep-link
  /// confirm screen to show the group name before the player commits.
  /// Provisions anonymous auth (silent) since previewing a group is itself a
  /// social action.
  ///
  /// Returns a [JoinCodeResult] rather than a bare nullable group so the
  /// caller can distinguish "code genuinely doesn't exist" from "couldn't
  /// reach Firebase" — conflating those into one null used to make an
  /// offline/timeout failure show a misleading "invalid or expired link"
  /// message instead of a retryable connection error.
  Future<JoinCodeResult> previewGroupForCode(String code) async {
    final uid = await ensureSignedIn();
    if (uid == null) {
      return const JoinCodeResult(status: JoinCodeStatus.offline);
    }
    try {
      final cleanCode = code.trim().toUpperCase();
      final groupId = await _client.resolveCode(cleanCode).timeout(_kSocialOpTimeout);
      if (groupId == null) {
        return const JoinCodeResult(status: JoinCodeStatus.codeNotFound);
      }
      final group = await _client
          .previewGroup(groupId: groupId, uid: uid, code: cleanCode)
          .timeout(_kSocialOpTimeout);
      if (group == null) {
        return const JoinCodeResult(status: JoinCodeStatus.codeNotFound);
      }
      return JoinCodeResult(status: JoinCodeStatus.success, group: group);
    } catch (e) {
      debugPrint('SocialService: previewGroupForCode failed: $e');
      return const JoinCodeResult(status: JoinCodeStatus.offline);
    }
  }

  /// Join a group by its shareable code. Provisions anonymous auth + profile
  /// if needed (first-time-user deep-link path).
  Future<JoinCodeResult> joinByCode({
    required String code,
    required String displayName,
  }) async {
    final uid = await ensureSignedIn();
    if (uid == null) {
      return const JoinCodeResult(status: JoinCodeStatus.offline);
    }
    try {
      final cleanCode = code.trim().toUpperCase();
      final groupId = await _client.resolveCode(cleanCode).timeout(_kSocialOpTimeout);
      if (groupId == null) {
        return const JoinCodeResult(status: JoinCodeStatus.codeNotFound);
      }
      final nameResult = await setDisplayName(uid, displayName);
      switch (nameResult.status) {
        case SetDisplayNameStatus.rejectedName:
          return const JoinCodeResult(status: JoinCodeStatus.rejectedName);
        case SetDisplayNameStatus.offline:
          return const JoinCodeResult(status: JoinCodeStatus.offline);
        case SetDisplayNameStatus.success:
          break;
      }
      // Asked before joining: afterwards, everyone is a member.
      final mine = await _client.myGroups(uid).timeout(_kSocialOpTimeout);
      await _beforeNewGroup(mine);
      await _client
          .joinGroup(groupId: groupId, uid: uid, code: cleanCode)
          .timeout(_kSocialOpTimeout);
      final group = await _client.getGroup(groupId).timeout(_kSocialOpTimeout);
      // Awaited, so that the group page already has today's result.
      if (group != null) {
        await _postUnposted([...mine.where((g) => g.id != groupId), group]);
      }
      return JoinCodeResult(
        status: JoinCodeStatus.success,
        group: group,
        alreadyMember: mine.any((g) => g.id == groupId),
      );
    } on GroupLimitException {
      return const JoinCodeResult(status: JoinCodeStatus.tooManyGroups);
    } catch (e) {
      debugPrint('SocialService: joinByCode failed: $e');
      return const JoinCodeResult(status: JoinCodeStatus.offline);
    }
  }

  /// All groups the signed-in player belongs to. Empty (never throws) if
  /// there's no local identity yet or the fetch fails. Also posts any result that could not be
  /// posted earlier, without waiting for it.
  Future<List<SocialGroup>> myGroups() async {
    if (!hasLocalIdentity) return [];
    final uid = _client.currentUid!;
    try {
      final groups = await _client.myGroups(uid).timeout(_kSocialOpTimeout);
      unawaited(_postUnposted(groups));
      return groups;
    } catch (e) {
      debugPrint('SocialService: myGroups failed: $e');
      return [];
    }
  }

  /// Takes the player out of one group, deleting their results there. Everything on the device
  /// stays. The group stays too, even with no members left.
  ///
  /// Calling it again is safe, whatever it returned.
  Future<LeaveGroupStatus> leaveGroup(String groupId) async {
    final uid = await ensureSignedIn();
    if (uid == null) return LeaveGroupStatus.unconfirmed;
    _leaving.add(groupId);
    try {
      // A result still being posted would land after the group was cleaned.
      // Bounded, because going back is blocked while this runs.
      await Future.wait([..._posting]).timeout(_kSocialOpTimeout);
      final groups = await _client.myGroups(uid).timeout(_kSocialOpTimeout);
      // Not listed: an earlier attempt got through.
      if (groups.any((g) => g.id == groupId)) {
        try {
          await _client.leaveGroup(groupId: groupId, uid: uid);
        } on TimeoutException {
          return LeaveGroupStatus.noAnswer;
        }
      }
      return LeaveGroupStatus.left;
    } catch (e) {
      debugPrint('SocialService: leaveGroup FAILED: $e');
      return LeaveGroupStatus.unconfirmed;
    } finally {
      _leaving.remove(groupId);
    }
  }

  // ---------------------------------------------------------------------------
  // Results + leaderboard
  // ---------------------------------------------------------------------------

  /// Post a finished puzzle to every group the player belongs to.
  ///
  /// Never throws and never blocks the win/loss screen. The result is saved on the device first
  /// (see [UnpostedResults]). If it cannot be posted now, it is posted the next time Friends
  /// connects.
  Future<void> writeResultToAllGroups({
    required String date,
    required String outcome,
    required int guessesUsed,
    required int par,
    required int scoreVsPar,
    required String lang,
  }) async {
    await keepResult(UnpostedResult(
      date: date,
      outcome: outcome,
      guessesUsed: guessesUsed,
      par: par,
      scoreVsPar: scoreVsPar,
      lang: lang,
    ));
    // Never used Friends: kept for a first group, and nothing is loaded or sent.
    if (!await resumeIdentity()) return;
    try {
      await _postUnposted(await _client.myGroups(_client.currentUid!).timeout(_kSocialOpTimeout));
    } catch (e) {
      debugPrint('SocialService: writeResultToAllGroups failed: $e');
    }
  }

  /// Saves a finished result on the device, so that a group joined later today can have it. Uses
  /// no network.
  Future<void> keepResult(UnpostedResult result) => UnpostedResults.add(result);

  /// Runs before the account is added to a group. Results still waiting go to the groups it is
  /// already in, and only today's stays: older ones were never meant for the new one.
  Future<void> _beforeNewGroup(List<SocialGroup> mine) async {
    if (mine.isNotEmpty) await _postUnposted(mine);
    final today = DateFormat('yyyy-MM-dd').format(_now());
    for (final r in await UnpostedResults.load()) {
      if (r.date != today) await UnpostedResults.remove(r.date);
    }
  }

  // Shared by every instance, because screens build their own [SocialService].
  static bool _deleting = false;
  static final Set<Future<void>> _posting = {};
  static final Set<String> _leaving = {};

  /// Posts every saved result to [groups]. A result stays saved until all of them have it.
  Future<void> _postUnposted(List<SocialGroup> groups) async {
    final post = _postAll(groups);
    _posting.add(post);
    try {
      await post;
    } finally {
      _posting.remove(post);
    }
  }

  Future<void> _postAll(List<SocialGroup> groups) async {
    final uid = _client.currentUid;
    final displayName = await cachedDisplayName();
    if (uid == null || displayName == null) return;
    final waiting = await UnpostedResults.load();
    if (waiting.isEmpty) return;
    if (groups.isEmpty) {
      // Not in a group yet. Keep the latest, so that joining one later today still shows it; older
      // ones were never meant for a group.
      for (final old in waiting.take(waiting.length - 1)) {
        await UnpostedResults.remove(old.date);
      }
      return;
    }
    for (final result in waiting) {
      if (_deleting) return;
      final posted = await Future.wait([
        for (final group in groups) _post(result, group.id, uid, displayName),
      ]);
      if (!posted.contains(false)) await UnpostedResults.remove(result.date);
    }
  }

  /// True if [groupId] now has a result from this player for that day.
  Future<bool> _post(UnpostedResult result, String groupId, String uid, String displayName) async {
    // Not posted, so the result stays saved in case the leave fails.
    if (_leaving.contains(groupId)) return false;
    try {
      await _client.writeResult(
        groupId: groupId,
        date: result.date,
        uid: uid,
        displayName: displayName,
        outcome: result.outcome,
        guessesUsed: result.guessesUsed,
        par: result.par,
        scoreVsPar: result.scoreVsPar,
        lang: result.lang,
      ).timeout(_kSocialOpTimeout);
      return true;
    } catch (e) {
      debugPrint('SocialService: writeResult failed for group $groupId: $e');
    }
    try {
      // The rules refuse a second result for the same day, so a refusal can mean "already there".
      return await _client
          .hasResult(groupId: groupId, date: result.date, uid: uid)
          .timeout(_kSocialOpTimeout);
    } catch (_) {
      return false;
    }
  }

  /// Ranked leaderboard for one group/day, with "not played yet" rows
  /// synthesized for members that have no result doc. Spoiler-safe: those
  /// rows carry no outcome/score fields.
  Future<List<LeaderboardEntry>> leaderboardFor({
    required String groupId,
    required String date,
  }) async {
    final group = await _client.getGroup(groupId).timeout(_kSocialOpTimeout);
    if (group == null) return [];

    final results =
        await _client.fetchResults(groupId: groupId, date: date).timeout(_kSocialOpTimeout);

    final entries = <LeaderboardEntry>[];
    for (final memberUid in group.memberUids) {
      final existing = results[memberUid];
      if (existing != null) {
        entries.add(existing);
        continue;
      }
      final name =
          await _client.getDisplayName(memberUid).timeout(_kSocialOpTimeout) ?? 'Anonymous';
      entries.add(LeaderboardEntry(uid: memberUid, displayName: name, played: false));
    }
    return rankLeaderboard(entries);
  }

  // ---------------------------------------------------------------------------
  // Data deletion (Play/GDPR)
  // ---------------------------------------------------------------------------

  /// "Delete my data": removes the player's server-side social identity.
  ///
  /// Deletes, in this order:
  ///   1. For each group the player is in: their past results and their membership, together (see
  ///      [SocialClient.leaveGroup]).
  ///   2. The `users/{uid}` profile doc (display name, notification fields).
  ///   3. The locally cached display name, reminder state and results waiting to be posted.
  ///
  /// Returns [DeleteMyDataStatus.notSignedIn] when there is no local identity. Returns
  /// [DeleteMyDataStatus.offline] if any server step fails; every step can be repeated safely.
  ///
  /// Root-caused live 2026-07-11: this used to gate on [hasLocalIdentity]
  /// alone, which is false on every fresh page load until Firebase is
  /// explicitly initialised THIS session (by design — see this class's own
  /// "degradation guarantee" doc comment). A RETURNING social user who opens
  /// Settings and taps "Delete my data" without first taking another social
  /// action in the same session hit that false negative and got told there
  /// was "nothing to delete," when in fact their profile/group data was
  /// still live server-side. [cachedDisplayName] is a local, zero-network
  /// SharedPreferences read that survives across page loads (unlike
  /// [hasLocalIdentity]), so it correctly distinguishes "never used Social,
  /// ever" from "used it before, just haven't re-initialised Firebase this
  /// load yet." [ensureSignedIn] is safe to call here even when already
  /// signed in — [SocialClient.signInAnonymously] returns the EXISTING
  /// persisted uid rather than minting a new one (verified live: the same
  /// uid was recovered after a full fresh browser-process reload of a
  /// persisted profile) — so this can never orphan the original identity.
  Future<DeleteMyDataResult> deleteMyData() async {
    final prefs = await SharedPreferences.getInstance();
    if (!hasLocalIdentity &&
        await cachedDisplayName() == null &&
        !prefs.containsKey(_kReminderPrefsKey)) {
      // Nothing on the server, but a result may be kept on the device.
      await UnpostedResults.clear();
      return const DeleteMyDataResult(DeleteMyDataStatus.notSignedIn);
    }
    final uid = await ensureSignedIn();
    if (uid == null) {
      return const DeleteMyDataResult(DeleteMyDataStatus.offline);
    }

    _deleting = true;
    try {
      // A result still being posted would land after its group was cleaned.
      await Future.wait([..._posting]);
      final groups = await _client.myGroups(uid).timeout(_kSocialOpTimeout);
      for (final group in groups) {
        await _client.leaveGroup(groupId: group.id, uid: uid);
      }
      await _client.deleteOwnProfile(uid).timeout(_kSocialOpTimeout);
      await prefs.remove(_kDisplayNamePrefsKey);
      await UnpostedResults.clear();
    } catch (e) {
      debugPrint('SocialService: deleteMyData FAILED: $e');
      return const DeleteMyDataResult(DeleteMyDataStatus.offline);
    } finally {
      _deleting = false;
    }

    await prefs.remove(_kReminderPrefsKey);
    await prefs.remove(_kReminderLangPrefsKey);
    return const DeleteMyDataResult(DeleteMyDataStatus.success);
  }
}

/// Construct the default [SocialService]. The optional [client] parameter
/// allows tests to inject a fake without touching Firebase.
SocialService buildSocialService({
  SocialClient? client,
  Future<bool> Function()? firebaseInitializer,
}) =>
    SocialService(client: client, firebaseInitializer: firebaseInitializer);
