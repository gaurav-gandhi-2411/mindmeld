/// A server for the join-link screen: one group, not yet joined.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';

class JoinService extends Fake implements SocialService {
  JoinService({this.name});

  /// The cached display name; without one, joining asks for it.
  final String? name;

  /// The answer to the join, which stays in flight until this is completed.
  final join = Completer<JoinCodeResult>();

  @override
  bool get hasLocalIdentity => false;

  @override
  Future<String?> cachedDisplayName() async => name;

  @override
  Future<void> sendWaiting() async {}

  @override
  Future<JoinCodeResult> previewGroupForCode(String code) async => JoinCodeResult(
        status: JoinCodeStatus.success,
        group: SocialGroup(
          id: 'g1',
          name: 'Crew',
          code: code,
          createdBy: 'bo',
          memberUids: ['bo'],
        ),
      );

  @override
  Future<JoinCodeResult> joinByCode({required String code, required String displayName, required String? Function() today}) =>
      join.future;
}
