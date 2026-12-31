/// Limits per account on friend groups: which writes are tried, which refusals are reported as a
/// limit, and what the player reads.
library;

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/social/join_flow_screen.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/social/group_quota.dart';
import 'package:mindmeld/social/social_client.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

FirebaseException _error(String code) => FirebaseException(plugin: 'cloud_firestore', code: code);

/// The server as [addGroup] sees it, recording the calls made.
class _Server {
  /// Errors for the next writes of each kind; a write with none left succeeds.
  final List<String> withQuota = [];
  final List<String> withoutQuota = [];

  Map<String, dynamic>? quota;
  bool quotaReadable = true;
  Set<String> memberOf = {};
  final List<String> calls = [];

  Future<void> _write(String name, List<String> errors) async {
    calls.add(name);
    if (errors.isNotEmpty) throw _error(errors.removeAt(0));
  }

  Future<void> add({bool creating = false}) => addGroup(
        groupId: 'new',
        creating: creating,
        withQuota: () => _write('quota', withQuota),
        withoutQuota: () => _write('plain', withoutQuota),
        readQuota: () async {
          calls.add('read');
          if (!quotaReadable) throw _error('permission-denied');
          return quota;
        },
        memberGroupIds: () async => memberOf,
        forget: (id) async => calls.add('forget $id'),
      );
}

final List<String> _twenty = [for (var i = 0; i < kMaxGroupsPerAccount; i++) 'g$i'];

Matcher _limit(GroupLimit limit) =>
    throwsA(isA<GroupLimitException>().having((e) => e.limit, 'limit', limit));

Matcher _code(String code) =>
    throwsA(isA<FirebaseException>().having((e) => e.code, 'code', code));

class _LimitClient extends Fake implements SocialClient {
  _LimitClient(this.limit);

  final GroupLimit limit;

  @override
  String? get currentUid => 'me';
  @override
  Future<String> signInAnonymously() async => 'me';
  @override
  Future<void> setDisplayName({required String uid, required String displayName}) async {}
  @override
  Future<List<SocialGroup>> myGroups(String uid) async => [];
  @override
  Future<String?> resolveCode(String code) async => 'g';
  @override
  Future<SocialGroup?> previewGroup({
    required String groupId,
    required String uid,
    required String code,
  }) async =>
      const SocialGroup(id: 'g', name: 'Crew', code: 'CODE', createdBy: 'a', memberUids: ['a']);
  @override
  Future<SocialGroup> createGroup({required String uid, required String name}) =>
      throw GroupLimitException(limit);
  @override
  Future<void> joinGroup({required String groupId, required String uid, required String code}) =>
      throw GroupLimitException(limit);
}

SocialService _service(GroupLimit limit) =>
    SocialService(client: _LimitClient(limit), firebaseInitializer: () async => true);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'social_display_name': 'Me'}));

  group('addGroup', () {
    test('writes the group with the quota document, and nothing else', () async {
      final server = _Server();
      await server.add();
      expect(server.calls, ['quota']);
    });

    test('falls back to the group alone when the rules do not know the quota', () async {
      final server = _Server()..withQuota.add('permission-denied');
      await server.add();
      expect(server.calls, ['quota', 'plain']);
    });

    test('does not fall back on any other error', () async {
      final server = _Server()..withQuota.add('unavailable');
      await expectLater(server.add(), _code('unavailable'));
      expect(server.calls, ['quota']);
    });

    test('a refusal under rules without the quota stays that refusal', () async {
      final server = _Server()
        ..withQuota.add('permission-denied')
        ..withoutQuota.add('permission-denied')
        ..quotaReadable = false;
      await expectLater(server.add(creating: true), _code('permission-denied'));
    });

    for (final (name, quota) in [
      ('no quota document', null),
      ('room in the list', <String, dynamic>{'groups': _twenty.sublist(1), 'created': 19}),
    ]) {
      test('a refusal with $name is not reported as a limit', () async {
        final server = _Server()
          ..withQuota.add('permission-denied')
          ..withoutQuota.add('permission-denied')
          ..quota = quota;
        await expectLater(server.add(creating: true), _code('permission-denied'));
      });
    }

    test('reports a full list of groups', () async {
      final server = _Server()
        ..withQuota.add('permission-denied')
        ..withoutQuota.add('permission-denied')
        ..quota = {'groups': _twenty, 'created': 3}
        ..memberOf = _twenty.toSet();
      await expectLater(server.add(), _limit(GroupLimit.member));
    });

    test('reports the limit on created groups for a create, not for a join', () async {
      _Server full() => _Server()
        ..withQuota.add('permission-denied')
        ..withoutQuota.add('permission-denied')
        ..quota = {'groups': <String>[], 'created': kMaxGroupsPerAccount};
      await expectLater(full().add(creating: true), _limit(GroupLimit.created));
      await expectLater(full().add(), _code('permission-denied'));
    });

    test('frees a place held by a group the account is no longer in, then retries', () async {
      final server = _Server()
        ..withQuota.add('permission-denied')
        ..withoutQuota.add('permission-denied')
        ..quota = {'groups': _twenty, 'created': 0}
        ..memberOf = _twenty.where((id) => id != 'g7').toSet();
      await server.add();
      expect(server.calls, ['quota', 'plain', 'read', 'forget g7', 'quota']);
    });
  });

  group('SocialService', () {
    test('create reports each limit', () async {
      for (final (limit, status) in [
        (GroupLimit.member, CreateGroupStatus.tooManyGroups),
        (GroupLimit.created, CreateGroupStatus.tooManyCreated),
      ]) {
        final result = await _service(limit).createGroup(groupName: 'Crew', displayName: 'Me');
        expect(result.status, status);
      }
    });

    test('join reports the limit', () async {
      final result = await _service(GroupLimit.member).joinByCode(code: 'code', displayName: 'Me');
      expect(result.status, JoinCodeStatus.tooManyGroups);
    });
  });

  group('screens', () {
    testWidgets('the invite screen says why the group cannot be joined', (tester) async {
      var done = false;
      await tester.pumpWidget(MaterialApp(
        home: JoinFlowScreen(
          code: 'CODE',
          date: '2026-12-31',
          lang: 'en',
          onDone: () => done = true,
          socialService: _service(GroupLimit.member),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Join group'));
      await tester.pumpAndSettle();
      expect(find.text(kGroupLimitJoinMessage), findsOneWidget);
      await tester.tap(find.text('Back to Warmer'));
      expect(done, isTrue);
    });

    for (final (limit, message) in [
      (GroupLimit.member, kGroupLimitCreateMessage),
      (GroupLimit.created, kCreatedLimitMessage),
    ]) {
      testWidgets('creating a group says why it was refused (${limit.name})', (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: SocialHomeScreen(date: '2026-12-31', lang: 'en', socialService: _service(limit)),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Create a group'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Crew');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
      });
    }

    testWidgets('joining by code says why it was refused', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: SocialHomeScreen(
          date: '2026-12-31',
          lang: 'en',
          socialService: _service(GroupLimit.member),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Join a group'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'CODE');
      await tester.tap(find.widgetWithText(FilledButton, 'Join'));
      await tester.pumpAndSettle();
      expect(find.text(kGroupLimitJoinMessage), findsOneWidget);
    });
  });
}
