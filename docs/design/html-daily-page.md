# Estimate: a plain HTML page for the daily puzzle

**Status:** estimate only, requested by GG on 2026-12-29. Not approved, and nothing is built.

**Idea:** serve the daily puzzle as a small HTML page, and load the Flutter app only for everything
else. On a slow phone the first answered guess would come after about 5 s. In the Flutter app the
guess box alone takes about 23 s.

## Expected speed (1.6 Mbps, 150 ms delay, 4x slower CPU)

| | Flutter app after W3 | HTML page |
|---|---|---|
| Download before today's first answered guess | about 4.4 MB (measured) | about 0.8 MB: page 40 KB (guess), puzzle 771 KB (measured) |
| Guess box on screen | 22.7 to 23.3 s (measured) | about 1 s (calculated) |
| First guess answered | not measured separately | about 5 s; 4.5 s with rank-sorted files; 3 s with the compact format (calculated) |

Unpacking the English puzzle in plain browser code took 0.11 to 0.17 s at 4x slower CPU (measured,
5 runs). The rest is download time plus about 0.6 s to connect.

## What it must do to match the app

- **Lookup:** hash the guess with the day's salt. Hinglish then tries other spellings, the
  normalised form and the loose form, in that order. Same "not in word list" and "already guessed" rules.
- **Ranks:** the same colour bands, closeness bar and "Top x%" text.
- **Hints:** at most 5 a day, each costing one guess.
- **Par and limit:** par 4, limit 15, from the puzzle file. Losing at the limit, and giving up.
- **Bot:** one step per guess, three strengths, and the on/off setting.
- **Streak:** next-day rule, reset on a loss, and the earned streak freezes.
- **Share:** exactly the same text, and the phone's share sheet.
- **Language switch:** English and Hinglish, each with its own progress and stats.
- **Also:** falling back to an earlier puzzle when a day is missing, offline play, screen readers,
  light and dark themes, and the result screen.

Packs, archive, stats, settings, Friends, reminders and first-run onboarding stay in Flutter.

## What the two would share

- **As is:** puzzle files, logo, icons, web address.
- **Needs moving:** saved progress. The app keeps it in a SQLite file inside browser storage, which a
  small page cannot read without a 0.4 MB library. Both would have to use simple browser storage,
  with a one-time move of existing players' streaks. **This is the riskiest part.**
- **Needs a hand-off:** posting a group member's result needs Firebase, so the page must load it
  after a win, or leave the result for the app to send.
- **Written twice:** all the rules above, in Dart and in JavaScript.

## Size of the work

About 6 pull requests: saved-progress move, rules in JavaScript, page and styling, offline and
routing, Friends hand-off, and cross-checks. Roughly 1,000 lines of page code, 400 lines of app
changes and 800 lines of tests (my guess, from the size of the matching Dart files).

## Keeping the two in step

1. One set of shared test cases (lookup, bands, streak, share text), run against both in CI. The
   spelling rules already work this way between Python and Dart.
2. A browser test that plays the same guesses in both and compares ranks, bot and share text.
3. A rule change must update both in the same pull request, or CI fails.

It is still two versions of the game to maintain, for as long as both exist.

## Recommendation

Decide from the three-profile measurements after the W3 deploy, and from how many real players are
on slow connections. If it goes ahead, do the saved-progress move first: if that cannot be made
safe for existing streaks, stop there.
