/// Feedback link, version, and the names a screen reader gets in Settings.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/config.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('the version shown is the one in pubspec.yaml', () {
    final version = RegExp(r'^version: ([0-9.]+)', multiLine: true)
        .firstMatch(File('pubspec.yaml').readAsStringSync())!
        .group(1);
    expect(AppConfig.version, version);
  });

  test('the feedback link names the version and edition, with spaces as %20', () {
    final uri = feedbackUri('hi-en').toString();
    expect(uri, startsWith('mailto:gauravgandhi429@gmail.com?subject=Warmer%20feedback%20'));
    expect(uri, isNot(contains('+')));
    expect(Uri.decodeComponent(uri.split('subject=').last),
        'Warmer feedback (version ${AppConfig.version}, Hinglish)');
    expect(Uri.decodeComponent(feedbackUri('en').toString()), endsWith(', English)'));
  });

  testWidgets('without a browser, Send feedback shows the address', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1200, 4000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(currentLang: 'en', onLangChanged: (_) {}, onReplayOnboarding: () {}),
    ));
    await tester.pump();
    expect(find.text(AppConfig.feedbackEmail), findsOneWidget);
    await tester.tap(find.text('Send feedback'));
    await tester.pump();
    expect(find.text('Email address copied'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).data,
        AppConfig.feedbackEmail);
  });

  testWidgets('each language radio button is named for a screen reader', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(currentLang: 'en', onLangChanged: (_) {}, onReplayOnboarding: () {}),
    ));
    await tester.pump();
    expect(tester.getSemantics(find.byType(Radio<String>).first).label, contains('English'));
    semantics.dispose();
  });
}
