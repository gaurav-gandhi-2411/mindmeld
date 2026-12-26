import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/features/win/win_screen.dart';

void main() {
  List<Guess> makeGuesses(int count) => List.generate(
        count,
        (i) => Guess(
          word: 'word$i',
          rank: 1000 - i,
          similarity: 0.5,
          band: TemperatureBand.hot,
        ),
      );

  group('par scoring via buildShareCard', () {
    test('under par shows negative delta', () {
      final text = buildShareCard(
          guesses: makeGuesses(6),
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 9,
          won: true);
      expect(text, contains('Par -3'));
    });

    test('exactly at par', () {
      final text = buildShareCard(
          guesses: makeGuesses(8),
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          won: true);
      // "Par\n" because no delta appended
      expect(text, contains('Par\n'));
    });

    test('over par shows positive delta', () {
      final text = buildShareCard(
          guesses: makeGuesses(12),
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          won: true);
      expect(text, contains('Par +4'));
    });

    test('hints count as +1 against par each', () {
      // 5 guesses + 3 hints = 8 effective; 8 - 8 = 0 → Par
      final text = buildShareCard(
          guesses: makeGuesses(5),
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          hintsUsed: 3,
          won: true);
      expect(text, contains('Par\n'));
    });

    test('no par line when parGuesses null', () {
      final text = buildShareCard(
          guesses: makeGuesses(5), puzzleNumber: 1, lang: 'en', won: true);
      expect(text, isNot(contains('Par')));
    });
  });

}
