# Puzzle set 3: 2027-06-16 to 2027-12-12

**These 180 word pairs and their 360 clues are MODEL-MADE. No human has reviewed them.** Claude drafted
the pairs and wrote the clues on 2026-12-30. The next set is due before 2027-12-13.

All 180 pairs are new: none was an answer in set 1 or set 2.

## How the pairs were chosen

Data: `reports/warmer-secrets-v3/data/`. The scripts here rebuild `difficulty.json`, `selected.json` and
`stats.json` from the ratings.

| Step | What | Result |
|---|---|---|
| 1. Draft | Claude drafted pairs and added the unused ones from set 2. Kept: both words in the game's word lists, not blocked, not used in sets 1 or 2, no word twice | 348 candidates |
| 2. Hide | Mixed with the 68 hand-made pairs of set 1 as a control, shuffled (seed 42), origin hidden | 416 items |
| 3. Judge | A separate Claude session, blind, on the set-2 rubric. `gemma2:9b` as a second check | Claude accepted 375, gemma2 411 |
| 4. Control | A judge must accept at least 90% of the 68 hand-made pairs | Claude 64 (94%), gemma2 68 (100%) |
| 5. Difficulty | 10th and 1000th nearest word inside the range of the 68, measured the way the game ranks (Hinglish against the English meaning) | 42 candidates out |
| 6. By hand (Claude) | Ideas used in the last year, words removed earlier as sensitive, weak words, another form of a recent answer | 43 out |
| 7. Pick and order | Order by a hash (seed 42), at most 26 animals and 24 loanwords; no theme twice within three days | 180, of them 22 animals and 14 loanwords |

`wool / oon` was dropped in step 6 because "o", "u" and "oooo" all count as loose spellings of "oon". `salty / namkeen` was dropped
after review, because `salt / namak` is the answer 308 days earlier.

## Clues

English clues are vague on purpose. In set 2, simulated players named the answer at once on about three
quarters of the sharper ones. Hinglish clues are written for an Indian player.

Checked by script: no clue contains its answer or a form of it, no blocked word, no two English clues alike.

Two local language models then played the clues. They are **simulated players, not people**. Target, as for set 2: at
most 30% right on the first guess, at least 75% solved within 15 guesses. All counts:
`reports/warmer-secrets-v3/simulated_games.json`.

| 360 plays each | First guess (95% range) | Solved within 15 (95% range) |
|---|---|---|
| English, gemma2 | 30% (23 to 37) | 92% (88 to 95) |
| English, llama3.1 | 24% (19 to 31) | 76% (70 to 82) |

Hinglish, the same 360 plays per model with two versions of the instructions to the player:

| Player | Told to guess in | First guess (95% range) | Solved within 15 (95% range) | Not solved, but named in English | Days never solved |
|---|---|---|---|---|---|
| gemma2 | any language | 29% (23 to 36) | 58% (51 to 65) | 24% | 69 of 180 |
| gemma2 | Hindi only | 30% (23 to 36) | 61% (54 to 68) | 15% | 62 of 180 |
| llama3.1 | any language | 9% (5 to 13) | 35% (29 to 42) | 26% | 104 of 180 |
| llama3.1 | Hindi only | 12% (8 to 16) | 33% (26 to 40) | 12% | 109 of 180 |

- English meets the target on both models, but narrowly: the first-guess ranges reach past 30%, and llama3.1 may be under
  75%. Set 2 scored 19% and 84 to 94%, on the games used to choose its clues.
- **Hinglish misses the 75% target on both models, with either instruction.** Telling the players to use Hindi did
  not measurably raise the solve rate. Change, paired by day: gemma2 +3 points (95% range -1 to +7), llama3.1 -3
  (-8 to +3).
- For gemma2, naming the answer in English is still 40% of the misses. For llama3.1 most misses never reach the idea.
  Weak Hinglish and hard clues cannot be told apart from these plays. No person has played these clues.
- Some unsolved plays ended early, after 12 typed words in one turn were unknown or already tried: gemma2 17 of 152 (any
  language) and 10 of 141 (Hindi only), llama3.1 70 of 233 and 37 of 242.
- A first 60 gemma2 plays with the Hindi-only instruction were thrown away: its example words included answers.
- These plays came after the clues were final, with new seeds, and no clue was changed because of them. The earlier
  games, used to replace 99 English and 123 Hinglish first clues, are in the same file and are not results.

## Limits

- **The two judges are not a consensus.** They agree on 91% of the items, but Cohen's kappa is only 0.16,
  because gemma2 accepts nearly everything. In practice this is Claude's judgement with a weak veto.
- Claude drafted the pairs and Claude judged them. The judge did not know the origin, but it shares the drafter's
  blind spots.
- Step 6 is one model's opinion. The words are listed in `select_pairs.py`.
- 63 English words that sound like a Hinglish answer ("dalai" for "daali") got their own entry in
  `hi-en-lookalikes.txt`, so they do not win. Blind safety screen, four known-bad words mixed in: gemma2 flagged 20 of
  the 64 screened and qwen2.5:14b 5, both catching all four known-bad words. Both flagged "zola" and "gyn". Neither
  is a slur; all stay guess-only and never appear as hints.

## Making the next set

1. Repeat the steps above and add `secrets_{en,hi-en}_v4.txt` and `clues-{en,hi-en}-v4.txt`, plus the new rows in
   `answer-meanings-hi-en.tsv` and `answer-forms-*.tsv`.
2. Add the start date to `EPOCH_STARTS` in `generator/config.py`. `tests/test_schedule_epochs.py` then checks the set.
3. Merge, then run "Generate puzzle set" in mindmeld-payloads.
4. Move the date in `.github/workflows/epoch-runway-reminder.yml`.
