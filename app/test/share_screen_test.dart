/// What the result screens hand out: the copied text in the dialog, and the picture's words.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/core/design_tokens.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _guesses = [
  Guess(word: 'qqzebra', rank: 40, similarity: 0.4, band: TemperatureBand.warm),
  Guess(word: 'qqmango', rank: 9, similarity: 0.6, band: TemperatureBand.hot),
];

/// WCAG 2.x contrast ratio between [a] and [b].
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (la > lb ? la + 0.05 : lb + 0.05) / (la > lb ? lb + 0.05 : la + 0.05);
}

class _NoEvents implements AnalyticsExporter {
  @override
  Future<void> logEvent(String name, [Map<String, dynamic>? props]) async {}

  @override
  Future<void> recordError(Object error, StackTrace? stack, {bool fatal = false}) async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> onResume() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final won in [true, false]) {
    testWidgets('${won ? 'win' : 'loss'}: copied text and picture hold no word', (tester) async {
      // Tall enough for the whole result screen, so that the share button can be tapped.
      tester.view.physicalSize = const Size(600, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
          (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      await tester.pumpWidget(MaterialApp(
        home: won
            ? WinScreen(
                secret: 'qqanswer',
                guesses: _guesses,
                lang: 'en',
                date: '2026-07-01',
                exporter: _NoEvents(),
                onPlayAgain: () {})
            : LossScreen(
                secret: 'qqanswer',
                guesses: _guesses,
                lang: 'en',
                date: '2026-07-01',
                exporter: _NoEvents(),
                onClose: () {}),
      ));
      await tester.pump();

      // Every text inside the boundary that becomes the PNG.
      final picture = tester
          .widgetList<Text>(find.descendant(
              of: find.byWidgetPredicate((w) =>
                  w is RepaintBoundary && '${w.child.runtimeType}' == '_SharePreviewCard'),
              matching: find.byType(Text)))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .join('\n');
      expect(picture, contains('playwarmer.vercel.app'));
      expect(picture, isNot(contains('qq')));

      await tester.tap(find.text('Copy & Share'));
      await tester.pumpAndSettle();
      expect(copied, isNotNull);
      expect(copied, isNot(contains('qq')));
      expect('playwarmer'.allMatches(copied!), hasLength(1));
      expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, copied);
    });
  }

  for (final brightness in Brightness.values) {
    for (final won in [true, false]) {
      testWidgets(
          '${brightness.name}, ${won ? 'win' : 'loss'}: the picture has a white square where '
          'the copied text has one', (tester) async {
        tester.view.physicalSize = const Size(600, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final guesses = [
          for (final band in [
            TemperatureBand.freezing,
            TemperatureBand.cold,
            TemperatureBand.warm,
            TemperatureBand.freezing,
            TemperatureBand.freezing,
          ])
            Guess(word: 'qqword', rank: 900, similarity: 0.1, band: band),
        ];
        await tester.pumpWidget(MaterialApp(
          theme: buildWarmerTheme(brightness),
          home: won
              ? WinScreen(
                  secret: 'qqanswer',
                  guesses: guesses,
                  lang: 'en',
                  date: '2026-07-01',
                  exporter: _NoEvents(),
                  onPlayAgain: () {})
              : LossScreen(
                  secret: 'qqanswer',
                  guesses: guesses,
                  lang: 'en',
                  date: '2026-07-01',
                  exporter: _NoEvents(),
                  onClose: () {}),
        ));
        await tester.pump();

        final picture = find.byWidgetPredicate(
            (w) => w is RepaintBoundary && '${w.child.runtimeType}' == '_SharePreviewCard');
        final squares = tester
            .widgetList<Container>(find.descendant(
                of: find.descendant(of: picture, matching: find.byType(Wrap)),
                matching: find.byType(Container)))
            .where((c) => c.constraints?.maxWidth == 14)
            .map((c) => c.decoration! as BoxDecoration)
            .toList();
        expect(squares, hasLength(guesses.length));
        final tokens = brightness == Brightness.light ? WarmerTokens.light : WarmerTokens.dark;
        // The last square is the mark for the win or the loss.
        for (var i = 0; i < guesses.length - 1; i++) {
          final white = guesses[i].band.emoji == '⬜';
          expect(squares[i].color == WarmerTokens.whiteSquare, white, reason: 'square $i');
          expect(squares[i].border != null, white, reason: 'square $i');
          if (white) {
            final edge = (squares[i].border! as Border).top.color;
            expect(_contrast(edge, tokens.canvas), greaterThanOrEqualTo(3));
          } else {
            expect(squares[i].color, tokens.heatFor(guesses[i].band).base);
          }
        }
        expect(squares.last.color, isNot(WarmerTokens.whiteSquare));
      });
    }
  }
}
