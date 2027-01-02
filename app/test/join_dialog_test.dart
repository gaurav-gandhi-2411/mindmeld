/// The dialogs on the Friends tab: joining with Enter, and what a player sees when something breaks.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/features/social/social_home_screen.dart';
import 'package:mindmeld/social/social_models.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Signed in, with a name and no groups. Every create and join fails.
class _BrokenService extends Fake implements SocialService {
  final joined = <String>[];

  @override
  bool get hasLocalIdentity => true;

  @override
  Future<String?> cachedDisplayName() async => 'Asha';

  @override
  Future<List<SocialGroup>> myGroups() async => [];

  @override
  Future<JoinCodeResult> joinByCode({required String code, required String displayName, required String? Function() today}) async {
    joined.add(code);
    throw StateError('internal detail');
  }

  @override
  Future<CreateGroupResult> createGroup({
    required String groupName,
    required String displayName,
    required String? Function() today,
  }) async =>
      throw StateError('internal detail');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_BrokenService> open(WidgetTester tester, String button) async {
    final service = _BrokenService();
    await tester.pumpWidget(MaterialApp(
      home: SocialHomeScreen(date: '2026-06-13', socialService: service),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text(button).first);
    await tester.pumpAndSettle();
    return service;
  }

  testWidgets('Enter in the join dialog joins', (tester) async {
    final service = await open(tester, 'Join a group');
    await tester.enterText(find.byType(TextField), ' ABC234 ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(service.joined, ['ABC234']);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('went wrong joining'), findsOneWidget);
    expect(find.textContaining('internal detail'), findsNothing);
  });

  testWidgets('a failure while creating a group shows no internal detail', (tester) async {
    await open(tester, 'Create a group');
    await tester.enterText(find.byType(TextField), 'Cousins');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('went wrong creating'), findsOneWidget);
    expect(find.textContaining('internal detail'), findsNothing);
  });
}
