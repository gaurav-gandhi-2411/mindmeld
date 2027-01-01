/// What back does (the browser's and the phone's): closes a pushed page, then returns to the
/// Puzzle tab, and only from there leaves the app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/core/payload_client.dart';
import 'package:mindmeld/core/payload_codec.dart';
import 'package:mindmeld/core/persistence.dart';
import 'package:mindmeld/features/onboarding/onboarding_screen.dart';
import 'package:mindmeld/features/packs/pack_selector_screen.dart';
import 'package:mindmeld/main.dart';
import 'package:mindmeld/social/social_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/join_service.dart';
import 'support/pump_until.dart';

const _date = '2099-01-01';

class _FixedClient extends PayloadClient {
  @override
  Future<PayloadResult> fetch(String lang, String date) {
    const salt = '7ca5996a071e2723';
    final json = jsonEncode({
      'v': 1,
      'lang': 'en',
      'date': _date,
      'model': 'test',
      'n': 10000,
      'salt': salt,
      'words': {
        PayloadCodec.hashWord('ocean', salt): [1, 65535],
      },
      'hints': const <List<dynamic>>[],
      's': 'TbCpaqQ=',
    });
    final DailyPayload payload = PayloadCodec.decode(
        Uint8List.fromList(GZipCodec().encode(utf8.encode(json))));
    return Future.value(PayloadResult(payload: payload, source: PayloadSource.bundledAsset));
  }
}

void main() {
  late Directory tmpDir;
  late String dbPath;

  /// How often the app asked to be left.
  late int left;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    left = 0;
    AppPersistence.resetForTest();
    tmpDir = await Directory.systemTemp.createTemp('mindmeld_back_');
    dbPath = p.join(tmpDir.path, 'test.db');
    await AppPersistence.instance.init(dbPath: dbPath);
  });

  tearDown(() async {
    await AppPersistence.instance.close();
    AppPersistence.resetForTest();
    await tmpDir.delete(recursive: true);
  });

  Future<void> boot(WidgetTester tester, {JoinService? invitedBy}) async {
    tester.view.physicalSize = const Size(600, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'SystemNavigator.pop') left++;
      return null;
    });
    await tester.pumpWidget(WarmerApp(
      overrides: AppOverrides(
        fixedDate: _date,
        lang: 'en',
        dbPath: dbPath,
        skipOnboarding: true,
        payloadClient: _FixedClient(),
        joinCode: invitedBy == null ? null : 'ABC234',
        socialService: invitedBy,
      ),
    ));
    await pumpUntilLoaded(tester);
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await settle(tester);
  }

  int selected(WidgetTester tester) =>
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

  testWidgets('from every other tab: to Puzzle, then out', (tester) async {
    await boot(tester);
    for (final label in ['Practice', 'Stats', 'Settings', 'Friends']) {
      await tab(tester, label);
      await back(tester);
      expect(selected(tester), 0, reason: label);
      expect(left, 0, reason: label);
    }
    await back(tester);
    expect(left, 1);
  });

  testWidgets('a pushed page closes first, and its tab stays', (tester) async {
    await boot(tester);
    await tab(tester, 'Settings');
    await tester.tap(find.widgetWithText(ListTile, 'Themed Packs'));
    await settle(tester);
    expect(find.byType(PackSelectorScreen), findsOneWidget);

    await back(tester);
    expect(find.byType(PackSelectorScreen), findsNothing);
    expect(selected(tester), 3);

    await back(tester);
    expect(selected(tester), 0);
    expect(left, 0);
  });

  testWidgets('a dialog closes before anything else', (tester) async {
    await boot(tester);
    await tab(tester, 'Settings');
    await tester.tap(find.text('Privacy policy'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    await back(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(selected(tester), 3);
    expect(left, 0);
  });

  testWidgets('the join screen closes to the puzzle, its name dialog first', (tester) async {
    await boot(tester, invitedBy: JoinService());
    await tester.tap(find.widgetWithText(FilledButton, 'Join group'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    await back(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Join "Crew"?'), findsOneWidget);

    await back(tester);
    await pumpUntilLoaded(tester);
    expect(find.text('Join "Crew"?'), findsNothing);
    expect(selected(tester), 0);
    expect(left, 0);

    await back(tester);
    expect(left, 1);
  });

  testWidgets('back while joining does what the close button does', (tester) async {
    final service = JoinService(name: 'Asha');
    await boot(tester, invitedBy: service);
    await tester.tap(find.widgetWithText(FilledButton, 'Join group'));
    await settle(tester);

    await back(tester);
    await pumpUntilLoaded(tester);
    expect(selected(tester), 0);
    expect(left, 0);

    // The late answer changes nothing.
    service.join.complete(const JoinCodeResult(status: JoinCodeStatus.offline));
    await settle(tester);
    expect(selected(tester), 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('"How to play" closes back to where it was opened', (tester) async {
    await boot(tester);
    await tab(tester, 'Settings');
    await tester.tap(find.text('How to play'));
    await settle(tester);
    expect(find.byType(OnboardingScreen), findsOneWidget);

    await back(tester);
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(selected(tester), 3);
    expect(left, 0);
  });
}
