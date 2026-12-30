/// Page language and pinch zoom on the web.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/main.dart';

void main() {
  testWidgets('the app stays in English on a Hindi device, so the page is lang="en"',
      (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('hi', 'IN')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    // Only the MaterialApp's configuration is needed, not the game behind it.
    late MaterialApp app;
    await tester.pumpWidget(Builder(builder: (context) {
      app = const WarmerApp().build(context) as MaterialApp;
      return const SizedBox();
    }));
    await tester.pumpWidget(MaterialApp(
      supportedLocales: app.supportedLocales,
      home: Builder(builder: (context) {
        return Text(Localizations.localeOf(context).toLanguageTag(),
            textDirection: TextDirection.ltr);
      }),
    ));
    expect(find.text('en'), findsOneWidget);
  });

  test('index.html allows pinch zoom after Flutter has forbidden it', () {
    final html = File('web/index.html').readAsStringSync();
    expect(html, contains('touch-action: pinch-zoom !important'));
    expect(html, contains("report('scale', function () { return scale.call(this) / zoom(this); });"));
    expect(html, contains("content = 'width=device-width, initial-scale=1.0';"));
  });
}
