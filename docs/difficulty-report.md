# How hard are Warmer's puzzles?

Written 2026-12-31. **Every number here comes from language models playing the game. No person has
played a puzzle to measure it.**

## Short answer

The target is the same for both languages: at most 30% of plays right on the first guess, and at
least 75% solved within 15 guesses.

| | English | Hinglish |
|---|---|---|
| Set 3 (drafted, not merged), measured after its clues were final | **Meets the target** on both models, narrowly | **Misses the 75% target** on both models: 58% and 35% solved |
| Set 2 (being played now) | Pooled totals meet it, but on the games used to choose the clues | **Misses it**: one model is over the first-guess limit, the other solves 58% |

A miss in Hinglish can mean a hard clue, or a model that is weak at Hinglish. These games cannot
separate the two.

## Who played

| Player | What it is | Role |
|---|---|---|
| `gemma2:9b` | 9-billion-parameter language model, 5.4 GB, run locally with Ollama | Sets 2 and 3 |
| `llama3.1:8b` | 8-billion-parameter language model, 4.9 GB, run locally with Ollama | Sets 2 and 3 |
| Claude | A hosted language model, and the author of the clues | Set 2, old clues only; not counted |
| "Solver A" | A program that guesses with the game's own embedding models, with noise added | Set 2, old clues only |

Sizes are from `ollama list` on the machine that ran the games. The player code is in
[`generator/evals/solvers/`](../generator/evals/solvers/).

A model sees what a player sees: the clue, and for each guess the rank, heat label and closeness
percentage. It gets no hints. A rejected or repeated word costs no guess
([`game.py`](../generator/evals/solvers/game.py)). "Solved" below means within 15 guesses.

## Which numbers are results

A clue that was rewritten because a model failed on it, and then scored by the same model on the
same games, looks better than it is.

| Games | Used to choose clues? | Treat as |
|---|---|---|
| Set 3 `fresh_replay`: every final clue, 2 new seeds per model | No | A result |
| Set 3 `selection_games` | Yes (99 English and 123 Hinglish first clues were replaced) | Not results. Not quoted here |
| Set 2 English, final totals | Yes: each day kept the better of two rewrites, scored on these games | Optimistic |
| Set 2 Hinglish, 64 days | The days are a 60-day sample plus every reworded day, not a random set | Indication only |

**So the set being played now has no clean measurement.**

## Set 3: 2027-06-16 to 2027-12-12 (drafted, not merged)

180 days, 2 plays per day per model, 360 plays in each row. The words and clues are model-made.
[PR #132](https://github.com/gaurav-gandhi-2411/mindmeld/pull/132) is an open draft.

| Language | Player | Right on the first guess | Solved within 15 | Days never solved |
|---|---|---|---|---|
| English | gemma2:9b | 30.0% (23.3 to 36.7) | 91.7% (87.8 to 95.3) | 11 of 180 |
| English | llama3.1:8b | 24.2% (18.1 to 30.6) | 76.4% (70.8 to 81.7) | 30 of 180 |
| **Hinglish** | gemma2:9b | 29.4% (23.1 to 35.8) | **57.8% (50.6 to 64.7)** | **69 of 180** |
| **Hinglish** | llama3.1:8b | 9.2% (5.3 to 13.6) | **35.3% (28.9 to 41.7)** | **104 of 180** |

Ranges are 95% bootstrap intervals that resample days (10,000 draws, seed 42), because the two
plays of a day are not independent. I recomputed them from the per-day counts in
[`simulated_games.json`](https://github.com/gaurav-gandhi-2411/mindmeld/blob/68349ac/reports/warmer-secrets-v3/simulated_games.json)
(commit `68349ac`). That file lists answers of future days, so do not open it if you play.

- English is close to the line. gemma2's first-guess range reaches 36.7%, over the 30% limit.
  llama3.1's solve range reaches down to 70.8%, under 75%.
- Hinglish is under 75% at the top of both ranges.

### Did a stricter instruction help Hinglish?

The plays above told the models that most answers are Hindi. They were repeated with "every guess
must be a Hindi word", on the same clues, days and seeds. Only totals were saved for the second
run, so these are quoted from the file and from the
[set 3 notes](https://github.com/gaurav-gandhi-2411/mindmeld/blob/68349ac/generator/evals/secrets_v3/README.md),
not recomputed.

| Player | Instruction | Solved within 15 | Unsolved, but the answer was named in English |
|---|---|---|---|
| gemma2:9b | any language | 57.8% | 24.4% of plays |
| gemma2:9b | Hindi only | 60.8% (54.2 to 67.5) | 15.0% of plays |
| llama3.1:8b | any language | 35.3% | 26.4% of plays |
| llama3.1:8b | Hindi only | 32.8% (26.4 to 39.7) | 12.5% of plays |

Paired by day, the change was +3 points for gemma2 (95% range -1 to +7) and -3 for llama3.1
(-8 to +3). The instruction did not measurably raise the solve rate.

Some plays ended early, after 12 unknown or repeated words in one turn: gemma2 17 of 152 unsolved
plays (any language) and 10 of 141 (Hindi only), llama3.1 70 of 233 and 37 of 242.

## Set 2: 2026-12-18 to 2027-06-15 (being played now)

Source:
[`simulated_difficulty_2026-12-27.json`](../generator/evals/reports/simulated_difficulty_2026-12-27.json),
section `after_clue_rewrite` (last changed in `d35d2d5`). It lists answers of future days, so do
not open it if you play.

3 plays per day per model. Only totals were saved, not per-day counts, so the ranges are 95% Wilson
intervals over plays. **They are too narrow**, because they treat plays of one day as independent.
On set 3, ranges that resample days came out 1.2 to 1.4 times as wide as Wilson ranges.

| Language | Player | Days | Plays | Right on the first guess | Solved within 15 |
|---|---|---|---|---|---|
| English | gemma2:9b | 169 | 507 | 18.9% (15.8 to 22.6) | 93.7% (91.2 to 95.5) |
| English | llama3.1:8b | 169 | 507 | 19.1% (15.9 to 22.8) | 83.8% (80.4 to 86.8) |
| **Hinglish** | gemma2:9b | 64 | 192 | **46.9% (39.9 to 53.9)** | 88.5% (83.3 to 92.3) |
| **Hinglish** | llama3.1:8b | 64 | 192 | 27.6% (21.8 to 34.3) | **58.3% (51.3 to 65.1)** |

Day by day, the rule needs both models to pass on that day:

| | Days meeting it |
|---|---|
| English | 76 of 169 |
| Hinglish | 5 of 64 |

With 3 plays per model, one day's result is mostly noise.

Other limits of these numbers:

- They cover days from 2026-12-29. The puzzles published for 29 and 30 December carry different
  clues (checked against `mindmeld-payloads` `a670842`).
- Three English clues were replaced afterwards and are not in the totals.
- The Hinglish games used the older instruction, under which models often answered in English.
- They were played on a slightly different word list from the final one (about 80 words differ,
  [PR #117](https://github.com/gaurav-gandhi-2411/mindmeld/pull/117)).
- 105 Hinglish days were not replayed.

Do not compare set 2 with set 3 row by row. The plays per day, the choice of days, the Hinglish
instruction and the way clues were selected all differ.

Why the clues were rewritten: with the first set 2 clues, English was far too easy. gemma2 and
llama3.1 named the answer on the first guess in 79% and 73% of plays, on 60 sampled days
([PR #117](https://github.com/gaurav-gandhi-2411/mindmeld/pull/117)).

## Do the players agree on which days are hard?

Set 2, old clues. Spearman correlation between players across days (1 is full agreement, 0 is
none), with the 95% ranges saved in the same file. Quoted, not recomputed.

| Pair | English | Hinglish |
|---|---|---|
| gemma2 and llama3.1 | 0.49 (0.23 to 0.70) | 0.55 (0.34 to 0.73) |
| Solver A and gemma2 | -0.09 (-0.32 to 0.13) | 0.13 (-0.13 to 0.37) |
| Solver A and llama3.1 | 0.04 (-0.26 to 0.33) | 0.01 (-0.25 to 0.28) |

The two language models agree with each other only moderately. The embedding-based player does not
agree with either. So "day X is hard" is not established by any of them.

## What this does not show

- **How hard a puzzle is for a person.** No person has played these puzzles for measurement.
- Whether Hinglish misses because of the clues or because of the players' weak Hinglish.
- Anything about hints. The models had none.
- That a given day is too hard or too easy. The samples per day are 2 or 3.
- That a passing English number stays passing with real players. People may find the same clues
  harder or easier; nothing here says which.

## What will answer the question

**Completion rates from the private test**: of the players who start a daily puzzle, how many
finish it, per language. The test is planned for 20 to 50 people
([Phase C spec](spec-phase-c.md), section 5). The events that count this exist, but analytics is
switched off today, so it has to be [switched on](analytics.md) first.

The guess limit of 15 and the drafted third set are to be decided from those rates.
