# Schedule epoch 2: model-generated secret pairs (2026-12-18)

**These 180 secret pairs and their clues are MODEL-GENERATED. They are NOT human-curated.** The owner approved this process (GG decision A, 2026-12-18), and no
human reviewed the individual words or clues. The 68 epoch-1 pairs in `vocab/secrets_{lang}.txt`
are the earlier fixed list, used here as the reference (the repo has no record of a person reviewing
them), and every published date before 2026-12-18 still uses them
(`tests/test_schedule_epochs.py`).

Why an epoch and not an append: the schedule cycles, so `schedule[(date - START_DATE) % len]`
would remap every already-published date if the list grew. `config.EPOCH2_START` switches
`secret_for_date`/`clue_for_date` (with no explicit list) to `secrets_{lang}_v2.txt` /
`clues-{lang}-v2.txt`, indexed from 2026-12-18. Epoch 2 cycles after 180 days, on 2027-06-16, and
that would repeat a secret within 365 days, so an epoch 3 is needed before then.

**How the pairs were judged.** Claude judged every pair; qwen2.5:7b ran a permissive second
check. Acceptance of the 68 existing pairs: Claude 0.9265, qwen 0.9853. Cohen's
kappa between the two: 0.248 over all 366 items and -0.025 over the existing pairs alone, so
this is **not a two-judge consensus**: in practice it is Claude's judgement plus a qwen veto.
The rubric was revised once, after Claude failed calibration on v1 (0.897 < 0.90). After
judging, the game's automated validators and difficulty matching filtered the pairs, and the
clues passed a mechanical spoiler gate and a blind clue-match check (step 9).

Cost: $0. Claude ran under Claude Max, and qwen2.5:7b ran locally through Ollama on an RTX 3070,
with thermal pauses (`ollama_common.py`).

**Changed 2026-12-27, before those days were played:** five pairs repeated an idea already used within
365 days (for example hill/parbat after mountain/pahad). They were replaced with unused pairs that both
judges had accepted and that sit inside the difficulty range: darkness/andhera, grapes/angoor,
brother/bhai, anger/gussa, wall/deewar. Claude wrote the new clues; no second model or human reviewed them.
The data files in `reports/warmer-secrets-v2/data/` still show the original selection.

**Changed again 2026-12-27, for unplayed days only:**

- Five more pairs repeated an idea within 365 days and were replaced the same way: mop/pocha,
  paneer/paneer, piano/piano, football/football, computer/computer. Loanwords are now 28 of 180,
  above the original cap of 24.
- bag/thaila became salt/namak: no simulated player found "thaila" with any of three clues.
- Claude rewrote all 169 unplayed English clues, because simulated players named the answer at once
  on about three quarters of the old ones. Days that missed the target got a second rewrite, and each day keeps
  the better of the two. 27 Hinglish clues changed too, five of them for the new pairs.
- Results, and every English day that still misses the target, are in
  `../reports/simulated_difficulty_2026-12-27.json` under `after_clue_rewrite`. They describe two
  local language models, not people. No human reviewed the new clues.

## Pipeline

| Step | What | Script | Result |
|---|---|---|---|
| 1. Generate | Two families, blind to each other, with the same brief (`GEN_BRIEF.md`) | Claude subagents; `qwen_generate.py` (seed 42, checkpointed) | Claude 240 (two batches), qwen 130 (saturated: its last batches added 0 new pairs). After merging: 298 unique candidates, 72 proposed by both |
| 2. Blind items | Candidates plus the 68 epoch-1 pairs, shuffled with seed 42, origin hidden | `make_items.py` | 366 items (`reports/warmer-secrets-v2/data/items.json`); origins kept apart in `reports/warmer-secrets-v2/data/key.json` |
| 3. Rate | Each family rates every item on `RUBRIC.md`: valid_word, fair_difficulty, unambiguous, inoffensive. Accept means all four are true | Claude subagent (blind); `qwen_rate.py` (temperature 0) | `reports/warmer-secrets-v2/data/ratings_claude.json`, `reports/warmer-secrets-v2/data/ratings_qwen.json`, 0 unparsed |
| 4. Calibrate | Each judge must accept at least 90% of the 68 existing pairs | `select_pairs.py` | Rubric v1 FAILED: Claude 61/68 = 0.897. Rubric v2 PASSED: Claude 63/68 = 0.926, qwen 67/68 = 0.985 |
| 5. Agreement | Cohen's kappa on accept/reject | `select_pairs.py` | 0.248 over all 366 items (321 agree); -0.025 over the 68 existing pairs alone |
| 6. Accept filter | Keep candidates Claude accepts and qwen does not reject | | 249/298 (0.836) |
| 7. Game validators | In vocab; not on the blocklists; no epoch-1 secret, including doubled-letter spelling variants; no duplicates; s@10 and s@1000 inside the epoch-1 range for both editions | `select_pairs.py`, `difficulty.py` (the game's own embedding models) | 212 survive |
| 8. Select | Seed-42 order, loanwords capped at the epoch-1 ratio (9/68, so 24 of 180) | `select_pairs.py`, `write_schedule.py` | 180 pairs (24 loanwords). Proposed by Claude only 109, qwen only 21, both 50 |
| 9. Clues | Claude wrote all 360 clues (180 per edition) in the epoch-1 style; the game's spoiler gate is mechanical; qwen reviewed every clue on its own | clue subagent; `tests/test_schedule_epochs.py::test_v2_spoiler_gate`; `qwen_clue_review.py` | 0 leaks; qwen accepted 360/360 (`reports/warmer-secrets-v2/data/qwen_clue_review.json`). A first pass left 9 clues unparsed because of a corrupted JSON key ("family_f Friendly"), a decoding artefact that `canonical()` now maps; given qwen's leniency (below), this is a weak check. Blind clue match: an independent Claude, given each clue shuffled (seed 42) with the key withheld, picked its secret from all 180; after the guitar/mann swap fix in #93 it matched 360/360 |

Rejections by reason (candidates):

| Reason | Count |
|---|---|
| not accepted by both judges | 49 |
| difficulty outside the epoch-1 range | 27 |
| loanword cap | 22 |
| duplicate word (exact or spelling variant, e.g. platter/thaali kept, plate/thali dropped) | 5 |
| Hinglish not in vocab | 3 |
| English not in vocab | 1 |
| epoch-1 repeat (spelling-variant key) | 1 |

The epoch-1 repeat is a conservative false positive: sugarcane/ganna collides with gaana (song).

Difficulty, epoch 1 against selected (cosine similarity of the 10th and 1000th nearest vocab word,
from `reports/warmer-secrets-v2/data/stats.json`):

| Feature | Epoch 1 min / p50 / max | Selected min / p50 / max |
|---|---|---|
| en s@10 | 0.504 / 0.628 / 0.750 | 0.505 / 0.628 / 0.746 |
| en s@1000 | 0.289 / 0.369 / 0.402 | 0.308 / 0.374 / 0.401 |
| hi-en s@10 | 0.689 / 0.767 / 0.935 | 0.692 / 0.776 / 0.921 |
| hi-en s@1000 | 0.484 / 0.581 / 0.652 | 0.492 / 0.597 / 0.652 |

## Read these numbers with their limits

- **The rubric was revised once, after calibration failed.** v1 asked for literal translation and
  a single meaning. That rejected existing pairs that follow the list's own documented
  convention: "same concept, different language" and "culturally tuned, not literal
  translations". v2 restates three criteria to that convention; fair_difficulty is unchanged.
  Both judges re-rated all 366 items blind under v2. History is in `RUBRIC_HISTORY.md`, which no
  judge saw. v1's Claude ratings are kept in `reports/warmer-secrets-v2/data/ratings_claude_v1.json`.
- **Kappa is low, and the reason is prevalence.** qwen accepts almost everything: 277/298
  candidates and 67/68 existing pairs. When one rater nearly always says yes, chance agreement is
  high, so kappa sits near zero even at 88% raw agreement. In practice, the accept filter is Claude's
  stricter judgement plus a qwen veto on 11 candidates. qwen is a weak second judge, not an
  independent equal.
- Even under v2, the Claude judge still rejects 5 existing pairs (coffee/chai, music/gaana,
  sunrise/subah, letter/khat, lightning/bijli), so it is stricter than that list.
- Difficulty is measured with the game's own embedding models. Players, who decide real
  difficulty, have not seen these words. The par model (`rival.py`) is RNG-based and does not
  use them.
