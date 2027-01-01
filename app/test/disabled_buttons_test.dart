/// A disabled button looks unlike an enabled one and can still be read (4.5:1).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/design_tokens.dart';

/// WCAG 2.x contrast ratio between [a] and [b].
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

void main() {
  for (final brightness in Brightness.values) {
    final theme = buildWarmerTheme(brightness);
    final tokens = theme.extension<WarmerTokens>()!;

    /// The label colour of the button reading [label], as drawn.
    Color drawn(WidgetTester tester, String label) => tester
        .widget<RichText>(
            find.descendant(of: find.text(label), matching: find.byType(RichText)))
        .text
        .style!
        .color!;

    for (final (kind, button) in [
      ('outlined', (String l, VoidCallback? f) => OutlinedButton(onPressed: f, child: Text(l))),
      ('text', (String l, VoidCallback? f) => TextButton(onPressed: f, child: Text(l))),
      ('filled', (String l, VoidCallback? f) => FilledButton(onPressed: f, child: Text(l))),
    ]) {
      testWidgets('${brightness.name}: a disabled $kind button', (tester) async {
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Column(children: [button('on', () {}), button('off', null)]),
          ),
        ));

        final off = drawn(tester, 'off');
        expect(off, isNot(drawn(tester, 'on')));
        expect([tokens.text2, tokens.text3], contains(off));
        // A filled button carries its own fill; the others sit on the page or a card.
        final grounds = kind == 'filled' ? [tokens.hairline] : [tokens.canvas, tokens.surface];
        for (final ground in grounds) {
          expect(_contrast(off, ground), greaterThanOrEqualTo(4.5),
              reason: _contrast(off, ground).toStringAsFixed(2));
        }
      });
    }
  }
}
