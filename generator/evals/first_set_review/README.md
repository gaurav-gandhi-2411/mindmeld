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

Planted items caught; **bold** means the judge counts. Agreement between Claude and gemma2 over all
208 items (Cohen's kappa): familiar 0.65, safe 0.91, clue 0.72. On the 136 they agree on 136, 134
and 136. All pairs of judges are in `reports/first-set-review/result.json`.

## Limits

- **Only safety had three judges that count.** Clues had two. Familiarity had two only if gemma2's first
  round is used. No judge, counted or not, called any of the 136 words unfamiliar.
- **The method changed after round 1**, because of the planted items. In round 1 all three questions
  were in one call, and the local models missed most planted clues. In round 2 each question had its own
  call. Clues that contain the answer are now found by the game's own spoiler check, because gemma2
  missed five of those six and none of the ten that describe something else. qwen3 was added
  when llama3.1 did not count on any question. Round 1 passed all 136 on everything; it is in `round1/`.
- Claude judged once, all three questions together. It may also have written some of these clues.
- This does not check that the two words of a pair mean the same. An earlier check did, with Claude and
  qwen2.5: see `../secrets_v2/README.md`. Claude rejected five pairs (coffee/chai, music/gaana,
  sunrise/subah, letter/khat, lightning/bijli) and qwen2.5 one (bridge/pul).

## Reproduce

From `generator/`, with Ollama running:

```
python evals/first_set_review/review_first_set.py items OUT
python evals/first_set_review/review_first_set.py rate OUT gemma2:9b
python evals/first_set_review/review_first_set.py report OUT
```

Claude's ratings came from a separate Claude session that saw only `items.json`.
