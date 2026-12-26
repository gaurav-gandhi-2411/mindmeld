/// What the player reads after a guess. Asserts the text on screen, because an earlier test checked
/// only its own copy of the formula while the app showed the best guess as "Top 99.9%".
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/features/archive/archive_screen.dart';
import 'package:mindmeld/features/puzzle/guess_tile.dart';
import 'package:mindmeld/features/win/win_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const int _en = 54878;
const int _hi = 10509;

Guess _guess(int rank, int n, {double similarity = 0.5}) =>
    Guess(word: 'word', rank: rank, similarity: similarity, band: bandForRank(rank, n));

Future<void> _pump(WidgetTester tester, Widget child) =>
    tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));

void main() {
  group('best guess line', () {
    for (final (rank, n, label) in [
      (1, _en, '#1 · Top 0.1%'),
      (548, _en, '#548 · Top 1%'),
      (2700, _en, '#2700 · Top 5%'),
      (34420, _en, '#34420 · Top 63%'),
      (_en, _en, '#$_en · Top 100%'),
      (6187, _hi, '#6187 · Top 59%'),
    ]) {
      testWidgets('rank $rank of $n reads "$label" and shows no par', (tester) async {
        await _pump(tester, BestGuessRow(guess: _guess(rank, n), vocabSize: n));
        expect(find.text(label), findsOneWidget);
        expect(find.textContaining('Par'), findsNothing);
      });
    }

    test('a better rank never reads worse', () {
      double value(int r) =>
          double.parse(topPercentLabel(r, _hi).replaceAll(RegExp('[^0-9.]'), ''));
      for (var r = 2; r <= _hi; r++) {
        expect(value(r), greaterThanOrEqualTo(value(r - 1)), reason: 'rank $r');
      }
    });
  });

  group('closeness on a guess row', () {
    for (final (rank, n, similarity, label) in [
      (1, _en, 1.0, '100%'),
      (2, _en, 0.9, '94%'),
      // Real guesses that used to read 58.6% and 72.9%.
      (34420, _en, 0.172, '4%'),
      (6187, _hi, 0.458, '6%'),
      (_en, _en, -0.2, '0%'),
    ]) {
      testWidgets('rank $rank of $n reads $label', (tester) async {
        await _pump(
            tester, GuessTile(guess: _guess(rank, n, similarity: similarity), vocabSize: n));
        expect(find.text(label), findsOneWidget);
      });
    }

    test('every freezing guess stays at 15% or less, and closer never reads lower', () {
      for (final n in [_en, _hi]) {
        for (var r = 2; r <= n; r++) {
          expect(closenessPercent(r, n), lessThanOrEqualTo(closenessPercent(r - 1, n)));
          if (bandForRank(r, n) == TemperatureBand.freezing) {
            expect(closenessPercent(r, n), lessThanOrEqualTo(15), reason: 'rank $r of $n');
          }
        }
      }
    });
  });

  group('loss message', () {
    for (final (rank, message) in [
      (12, 'Your best: Scorching #12 — so close!'),
      (400, 'Your best: Hot #400 — so close!'),
      (2000, 'Your best: Warm #2000'),
      (34420, 'Your best: Freezing #34420'),
    ]) {
      testWidgets('best rank $rank reads "$message"', (tester) async {
        SharedPreferences.setMockInitialValues({});
        await tester.pumpWidget(MaterialApp(
          home: LossScreen(
            secret: 'hope',
            guesses: [_guess(rank, _en)],
            lang: 'en',
            date: '2026-12-26',
            onClose: () {},
          ),
        ));
        await tester.pump();
        expect(find.text(message), findsOneWidget);
      });
    }
  });

  group('archive dates', () {
    final now = DateTime(2026, 12, 20, 9);

    test('days that were never published are left out', () {
      final dates = archiveDates(now, {'2026-06-12', '2026-11-30', '2026-12-18', '2026-12-25'});
      expect(dates, ['2026-12-18', '2026-11-30', '2026-06-12']);
    });

    test('an unreadable published list keeps every past day', () {
      final dates = archiveDates(now, null);
      expect(dates.first, '2026-12-19');
      expect(dates.last, ArchiveScreen.startDate);
      expect(dates.length, 191);
    });

    test('is empty on launch day', () {
      expect(archiveDates(DateTime(2026, 6, 12), null), isEmpty);
    });
  });
}
