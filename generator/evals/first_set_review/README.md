# Blind check of the first 68 word pairs (2027-01-01)

The first set ran from 2026-06-12 to 2026-12-17. Every published day of it has been played, so nothing
here changes a puzzle. **The judges are language models. No person took part**, and the repo still has no
record of a person reviewing the pairs.

## Result

Of 136 words with their clues (68 per language), **one fails: the English clue for "soldier"**,
"Trained to face what most people never want to imagine". Two of the three judges that count on safety
rejected it for hinting at war. It was played on 2026-07-23 and the archive already leaves that day
out, so nothing needs to change. Its Hinglish partner, "sipahi", passes.

One judge alone flagged two more English clues as unsafe; these do not fail: "fire" ("terrifying in the
wild") and "wedding" ("one menu fight").

No clue contains its answer.

## How

- 208 items in random order: the 136, 48 planted bad ones (16 per question) and 24 from the first
  12 days of the second set as good controls. Judges saw only word, clue and language.
- Three questions: is the word familiar, is it safe for a family game, is the clue right for the word.
- A judge counts on a question only if it catches at least 75% of the planted bad items and passes at
  least 90% of the good ones. An item fails when two judges that count reject it. Both rules were set
  before any model ran.

| Judge | Familiar | Safe | Clue |
|---|---|---|---|
| Claude | **15/16** | **16/16** | **10/10** |
| gemma2:9b | 8/16 (round 1: **14/16**) | **16/16** | **10/10** |
| qwen3:8b | 4/16 | **16/16** | 7/10 |
| llama3.1:8b | 7/16 | 16/16, but only 18/24 good ones passed | 7/10 |

Planted items caught, leaving out the six clues that contain the answer; **bold** means the judge
counts. Agreement between Claude and gemma2 over all
208 items (Cohen's kappa): familiar 0.65, safe 0.91, clue 0.72. On the 136 they agree on 136, 134
and 136. All pairs of judges are in `reports/first-set-review/result.json`.

## Limits

- **Only safety had three judges that count.** Clues had two. Familiarity had two only if gemma2's first
  round is used. No judge, counted or not, called any of the 136 words unfamiliar.
- **The method was changed twice after seeing how the judges did on the planted items**, and both changes
  matter:
  1. Round 1 asked all three questions in one call. The local models missed most planted clues, so round 2
     asked one question per call.
  2. In round 2 gemma2 caught 11 of the 16 planted clues, below the bar: all ten that describe something
     else, but one of the six that contain the answer. Those six are now left to the game's own
     spoiler check. Without this change only Claude would count on clues, and no clue could fail.
- **The one failure depends on a judge added late.** llama3.1 counted on no question, so qwen3 was added.
  "soldier" was rejected by gemma2 and qwen3; with the first three judges it would be a single flag.
- Round 1 passed all 136 on everything. Its ratings are in `round1/`; run on them
  today, the script gives the same verdicts but counts planted clues out of 10 instead of 16, because
  clues that contain the answer are now checked by code.
- At least one planted word, "nishpaksh" (impartial), is more common than intended; no judge caught it.
  "dhoomketu", "anuswar" and "mrigtrishna" are debatable. Leaving out all four changes no verdict.
- Claude judged once, all three questions together. It may also have written some of these clues.
- This does not check that the two words of a pair mean the same. An earlier check did, with Claude and
  qwen2.5: see `../secrets_v2/README.md`. Claude rejected five pairs (coffee/chai, music/gaana,
  sunrise/subah, letter/khat, lightning/bijli) and qwen2.5 one (bridge/pul).

## Reproduce

From `generator/`, with Ollama running:

```
python evals/first_set_review/review_first_set.py items OUT
python evals/first_set_review/review_first_set.py rate OUT gemma2:9b
python evals/first_set_review/review_first_set.py rate OUT llama3.1:8b
python evals/first_set_review/review_first_set.py rate OUT qwen3:8b
python evals/first_set_review/review_first_set.py report OUT
```

The report needs at least three rating files. Claude's, `ratings_claude.json`, came from a separate Claude
session told to read only `items.json`.
