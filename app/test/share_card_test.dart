import 'package:flutter_test/flutter_test.dart';
import 'package:mindmeld/core/models.dart';
import 'package:mindmeld/features/win/win_screen.dart';

void main() {
  group('buildShareCard', () {
    List<Guess> makeGuesses(List<TemperatureBand> bands) {
      return bands.asMap().entries.map((e) {
        return Guess(
          word: 'word${e.key}',
          rank: e.key + 2,
          similarity: 0.5,
          band: e.value,
        );
      }).toList();
    }

    test('share text contains puzzle number', () {
      final guesses = makeGuesses([TemperatureBand.scorching]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 42, lang: 'en');
      expect(text, contains('#42'));
    });

    test('share text contains emoji trail (loss path — last becomes 💀)', () {
      // In the loss path the terminal emoji is 💀 so the last guess's band
      // emoji (🟥) is replaced. All earlier band emojis still appear.
      final guesses = makeGuesses([
        TemperatureBand.freezing,
        TemperatureBand.cold,
        TemperatureBand.warm,
        TemperatureBand.hot,
        TemperatureBand.scorching,
      ]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en', won: false);
      expect(text, contains('⬜🟦🟨'));
      expect(text, isNot(contains('🟩')));
      expect(text, contains('🟨'));
      expect(text, contains('🟧'));
      // Last emoji replaced by 💀 in loss path.
      expect(text, contains('💀'));
    });

    // The whole text. Each band has its own square, so the square alone says which was reached.
    for (final (band, best) in [
      (TemperatureBand.freezing, '⬜'),
      (TemperatureBand.cold, '🟦'),
      (TemperatureBand.warm, '🟨'),
      (TemperatureBand.scorching, '🟥'),
    ]) {
      test('loss share text in full, best $best', () {
        final text = buildShareCard(
            guesses: makeGuesses([band, TemperatureBand.freezing]),
            puzzleNumber: 42,
            lang: 'en',
            won: false,
            streakEnded: true);
        expect(
            text,
            'Warmer #42 (English)  $best💀\n'
            "Didn't get it — best: $best · streak reset\n"
            'https://playwarmer.vercel.app/');
      });
    }

    test('share text in full: a square for every band, then the star', () {
      final text = buildShareCard(
          guesses: makeGuesses([
            TemperatureBand.freezing,
            TemperatureBand.cold,
            TemperatureBand.warm,
            TemperatureBand.hot,
            TemperatureBand.scorching,
            TemperatureBand.win,
          ]),
          puzzleNumber: 42,
          lang: 'en',
          parGuesses: 8,
          maxGuesses: 15,
          rivalSolveAt: 9,
          currentStreak: 3,
          won: true);
      expect(
          text,
          'Warmer #42 (English)  ⬜🟦🟨🟧🟥⭐\n'
          '6/15 · Par -2 · Beat Ember 🤖✓\n'
          '🔥 3 day streak\n'
          'https://playwarmer.vercel.app/');
    });

    test('share text in full: a round that stayed Freezing', () {
      final text = buildShareCard(
          guesses: makeGuesses(List.generate(8, (_) => TemperatureBand.freezing)),
          puzzleNumber: 42,
          lang: 'en',
          won: false);
      expect(
          text,
          'Warmer #42 (English)  ⬜⬜⬜⬜⬜⬜⬜💀\n'
          "Didn't get it — best: ⬜\n"
          'https://playwarmer.vercel.app/');
    });

    test('won guess replaced by star emoji', () {
      final guesses = [
        Guess(
            word: 'sea',
            rank: 1,
            similarity: 1.0,
            band: TemperatureBand.win),
      ];
      final text =
          buildShareCard(guesses: guesses, puzzleNumber: 1, lang: 'en');
      expect(text, contains('⭐'));
    });

    test('share text does NOT contain secret word "ocean"', () {
      final guesses = makeGuesses([
        TemperatureBand.freezing,
        TemperatureBand.hot,
        TemperatureBand.scorching,
      ]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en');
      expect(text, isNot(contains('ocean')));
    });

    test('share text does NOT contain any word from guesses list', () {
      final guesses = [
        Guess(
            word: 'water',
            rank: 79,
            similarity: 0.558,
            band: TemperatureBand.hot),
        Guess(
            word: 'river',
            rank: 200,
            similarity: 0.48,
            band: TemperatureBand.warm),
      ];
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 5, lang: 'en');
      expect(text, isNot(contains('water')));
      expect(text, isNot(contains('river')));
    });

    test('share text contains play URL', () {
      final guesses = makeGuesses([TemperatureBand.scorching]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en');
      expect(text.split('\n').last, 'https://playwarmer.vercel.app/');
      expect('playwarmer.vercel.app'.allMatches(text), hasLength(1));
    });

    test('win and loss, daily and pack: no guessed word in the text, the link once', () {
      // Sentinels that no fixed share wording contains. buildShareCard is given no answer, clue
      // or hint, so the guesses are the only words that could get in.
      final guesses = [
        for (final (i, word) in ['qqzebra', 'qqmango', 'qqanswer'].indexed)
          Guess(
              word: word,
              rank: 3 - i,
              similarity: 0.5,
              band: i == 2 ? TemperatureBand.win : TemperatureBand.warm),
      ];
      for (final won in [true, false]) {
        for (final packName in [null, 'Cricket']) {
          final text = buildShareCard(
              guesses: guesses,
              puzzleNumber: 7,
              lang: 'hi-en',
              parGuesses: 4,
              maxGuesses: 15,
              rivalSolveAt: 5,
              currentStreak: 3,
              won: won,
              packName: packName);
          expect(text, isNot(contains('qq')));
          expect(text.split('\n').last, 'https://playwarmer.vercel.app/');
          expect('playwarmer'.allMatches(text), hasLength(1));
        }
      }
    });

    test('emoji order matches guess chronological order', () {
      // Use win path so the last guess retains its band emoji (replaced by ⭐).
      // We need 3 guesses so the middle scorching is NOT the last.
      final guesses = makeGuesses([
        TemperatureBand.freezing,
        TemperatureBand.scorching,
        TemperatureBand.win,
      ]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en', won: true);
      final freezingIdx = text.indexOf('⬜');
      final scorchingIdx = text.indexOf('🟥');
      // Both must appear and freezing (⬜) must come before scorching (🟥).
      expect(freezingIdx, greaterThanOrEqualTo(0));
      expect(scorchingIdx, greaterThanOrEqualTo(0));
      expect(freezingIdx, lessThan(scorchingIdx));
    });

    test('English label in share text for en lang', () {
      final guesses = makeGuesses([TemperatureBand.hot]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en');
      expect(text, contains('(English)'));
    });

    test('Hinglish label in share text for hi-en lang', () {
      final guesses = makeGuesses([TemperatureBand.hot]);
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'hi-en');
      expect(text, contains('(Hinglish)'));
    });

    test('par under par shows negative delta', () {
      // 5 guesses - par 8 = -3; win path to get par line
      final guesses = makeGuesses(List.generate(5, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en', parGuesses: 8,
          won: true);
      expect(text, contains('Par -3'));
    });

    test('par at par shows Par with no delta', () {
      final guesses = makeGuesses(List.generate(8, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en', parGuesses: 8,
          won: true);
      expect(text, contains('Par\n'));
    });

    test('par over par shows positive delta', () {
      final guesses =
          makeGuesses(List.generate(12, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en', parGuesses: 8,
          won: true);
      expect(text, contains('Par +4'));
    });

    test('hints count against par', () {
      // 5 guesses + 2 hints = 7; 7 - 8 = -1; win path to get par line
      final guesses = makeGuesses(List.generate(5, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses,
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          hintsUsed: 2,
          won: true);
      expect(text, contains('Par -1'));
    });

    test('no par line when parGuesses is null', () {
      final guesses = makeGuesses(List.generate(5, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses, puzzleNumber: 1, lang: 'en', won: true);
      expect(text, isNot(contains('Par')));
    });

    // The whole text, as someone who has never opened the game receives it.
    for (final (solveAt, line) in [
      (9, '8/15 · Par · Beat Ember 🤖✓'),
      (8, '8/15 · Par · Tied Ember 🤖='),
      (7, '8/15 · Par · Ember won 🤖✗'),
    ]) {
      test('share text in full names Ember: "$line"', () {
        final guesses = makeGuesses(List.generate(8, (_) => TemperatureBand.hot));
        final text = buildShareCard(
            guesses: guesses,
            puzzleNumber: 42,
            lang: 'en',
            parGuesses: 8,
            maxGuesses: 15,
            rivalSolveAt: solveAt,
            currentStreak: 3,
            won: true);
        expect(
            text,
            'Warmer #42 (English)  🟧🟧🟧🟧🟧🟧🟧⭐\n'
            '$line\n'
            '🔥 3 day streak\n'
            'https://playwarmer.vercel.app/');
      });
    }

    test('beat Ember shown when player guesses < rivalSolveAt', () {
      final guesses = makeGuesses(List.generate(5, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses,
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          rivalSolveAt: 8,
          won: true);
      expect(text, contains('Beat Ember 🤖✓'));
    });

    test('tie shown when player guesses == rivalSolveAt', () {
      final guesses = makeGuesses(List.generate(8, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses,
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          rivalSolveAt: 8,
          won: true);
      expect(text, contains('Tied Ember 🤖='));
    });

    test('Ember won shown when player guesses > rivalSolveAt', () {
      final guesses =
          makeGuesses(List.generate(12, (_) => TemperatureBand.hot));
      final text = buildShareCard(
          guesses: guesses,
          puzzleNumber: 1,
          lang: 'en',
          parGuesses: 8,
          rivalSolveAt: 8,
          won: true);
      expect(text, contains('Ember won 🤖✗'));
    });

    test('streak shown when currentStreak > 1', () {
      final guesses = makeGuesses([TemperatureBand.hot]);
      final text = buildShareCard(
          guesses: guesses,
          puzzleNumber: 1,
          lang: 'en',
          currentStreak: 5,
          won: true);
      expect(text, contains('5 day streak'));
    });

    test('streak count not shown in win path when currentStreak <= 1', () {
      // Win path: streak count only shown when > 1.
      final guesses = makeGuesses([TemperatureBand.hot]);
      final text = buildShareCard(
          guesses: guesses,
          puzzleNumber: 1,
          lang: 'en',
          currentStreak: 1,
          won: true);
      expect(text, isNot(contains('day streak')));
    });

    // -----------------------------------------------------------------------
    // Themed packs (phase 6c) — packName changes line 1's format; daily output
    // (packName omitted) must stay byte-identical to every test above.
    // -----------------------------------------------------------------------

    test('pack game renders "Warmer · Bollywood #3 ..." on line 1', () {
      final guesses = makeGuesses([TemperatureBand.win]);
      final text = buildShareCard(
        guesses: guesses,
        puzzleNumber: 3,
        lang: 'en',
        packName: 'Bollywood',
        won: true,
      );
      final line1 = text.split('\n').first;
      expect(line1, startsWith('Warmer · Bollywood #3 (English)'));
    });

    test('pack game with Hinglish lang shows the Hinglish label after the pack name', () {
      final guesses = makeGuesses([TemperatureBand.hot]);
      final text = buildShareCard(
        guesses: guesses,
        puzzleNumber: 12,
        lang: 'hi-en',
        packName: 'Cricket',
        won: false,
      );
      final line1 = text.split('\n').first;
      expect(line1, startsWith('Warmer · Cricket #12 (Hinglish)'));
    });

    test('daily game (packName omitted) is byte-identical to the pre-pack format', () {
      final guesses = makeGuesses([TemperatureBand.scorching]);
      final withoutPackName = buildShareCard(
        guesses: guesses,
        puzzleNumber: 42,
        lang: 'en',
      );
      final explicitNullPackName = buildShareCard(
        guesses: guesses,
        puzzleNumber: 42,
        lang: 'en',
        packName: null,
      );
      expect(withoutPackName, equals(explicitNullPackName));
      final line1 = withoutPackName.split('\n').first;
      expect(line1, equals('Warmer #42 (English)  💀'));
      expect(line1, isNot(contains('·')));
    });
  });
}
