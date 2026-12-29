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
**Not done yet:** simulated players have not played these clues, so how hard they are is unmeasured.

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
