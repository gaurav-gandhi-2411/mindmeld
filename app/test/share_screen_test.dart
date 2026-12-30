/// What the result screens hand out: the copied text in the dialog, and the picture's words.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/analytics/firebase_exporter.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _guesses = [
  Guess(word: 'qqzebra', rank: 40, similarity: 0.4, band: TemperatureBand.warm),
  Guess(word: 'qqmango', rank: 9, similarity: 0.6, band: TemperatureBand.hot),
];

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
}
