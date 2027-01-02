/// Settings' section names are real headings that can be read in both themes.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// WCAG 2.x contrast ratio between [a] and [b].
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}: headings are headers with at least 4.5:1', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final theme = buildWarmerTheme(brightness);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: SettingsScreen(
          currentLang: 'en',
          onLangChanged: (_) {},
          onReplayOnboarding: () {},
          remindersEnabled: true,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));

      final titles = ['Language', 'Themed Packs', 'Race Ember', 'Difficulty', 'Notifications'];
      for (final title in titles) {
        // "Themed Packs" also names the row under its heading; the heading comes first.
        final heading = find.text(title).first;
        expect(tester.getSemantics(heading), matchesSemantics(label: title, isHeader: true));
        // The colour as drawn, with whatever fading the widgets above put on it.
        var opacity = 1.0;
        tester.element(heading).visitAncestorElements((element) {
          final widget = element.widget;
          if (widget is Opacity) opacity *= widget.opacity;
          // Also what AnimatedOpacity builds.
          if (widget is FadeTransition) opacity *= widget.opacity.value;
          return true;
        });
        final style = tester
            .widget<RichText>(find.descendant(of: heading, matching: find.byType(RichText)))
            .text
            .style!;
        expect(style.fontWeight, FontWeight.w600, reason: title);
        final color = style.color!;
        final drawn = Color.alphaBlend(
            color.withValues(alpha: color.a * opacity), theme.scaffoldBackgroundColor);
        final ratio = _contrast(drawn, theme.scaffoldBackgroundColor);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: '$title: ${ratio.toStringAsFixed(2)}');
      }
    });
  }
}
