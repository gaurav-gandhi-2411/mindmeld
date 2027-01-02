# Warmer

[![Unit tests](https://github.com/gaurav-gandhi-2411/mindmeld/actions/workflows/unit-tests.yml/badge.svg?branch=main)](https://github.com/gaurav-gandhi-2411/mindmeld/actions/workflows/unit-tests.yml)

A daily word game. You guess a hidden word, and each guess shows how close it is in meaning: a
rank, a heat label and a percentage. There is an English edition and a Hinglish edition (Hindi in
Latin letters). All model work happens before play, so a guess is a lookup in a file.

**Play: <https://playwarmer.vercel.app/>** (browser, installable as an app)

- One puzzle per language per day, with a clue.
- 15 guesses for puzzles dated 2026-12-31 onwards (12 to 15 before that). A word that is not in
  the list costs nothing.
- Up to 5 hints per puzzle. A hint uses one of your guesses.
- A tutorial, an archive, themed packs, stats, streaks, a share card, and private Friends groups.

The repository is called `mindmeld`, the game's earlier name.

## Run it

You need [uv](https://docs.astral.sh/uv/). The app also needs Flutter 3.44.2, the version CI uses.

Build one day of puzzles (PowerShell; the first run downloads two embedding models):

```powershell
cd generator
uv sync --frozen
$env:PYTHONUTF8 = "1"
uv run --frozen python build.py --days 1 --langs en,hi-en --out ..\payloads
```

Test and build the app:

```powershell
cd app
flutter pub get
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn --wasm
cd ..
node firebase-tests/perf/static_server.js app/build/web 8401
```

The last command serves the build at `http://127.0.0.1:8401/`. It reads the published puzzles.

## How it works

```mermaid
flowchart LR
  G["Python generator<br/>(embeddings, offline)"] -->|pull request| P["mindmeld-payloads<br/>static files on GitHub Pages"]
  P -->|one file per day and language| A["Flutter web app<br/>on Vercel"]
  A --> W["Offline worker"]
  A -. only for Friends .-> F["Firebase<br/>sign-in and Firestore"]
  M["Scheduled checks<br/>on GitHub Actions"] -.-> A
  M -.-> P
```

**Generator** ([`generator/`](generator/)). For each day it ranks every word in the list by
similarity to the answer and writes a compressed JSON file. The same machine builds the same bytes.

| Edition | Embedding model (revision pinned in `generator/config.py`) | Words per day |
|---|---|---|
| English | `sentence-transformers/all-MiniLM-L6-v2` | 54,407 to 54,410 |
| Hinglish | [`gauravgandhi2411/hinglish-relatedness-sbert`](https://huggingface.co/gauravgandhi2411/hinglish-relatedness-sbert), fine-tuned from `l3cube-pune/indic-sentence-bert-nli` | 19,713 to 19,717 |

Hinglish days are ranked against the answer's English meaning, and frequent Hindi words are
embedded from their Devanagari spelling. Both changes work around the model reading Latin-script
Hindi partly by spelling.

| Published puzzle files, 2026-12-31 to 2027-06-15 | Size (gzipped, 1 KB = 1,000 bytes) | Limit |
|---|---|---|
| English | 655 to 770 KB | 1,500 KB |
| Hinglish | 358 to 404 KB | 420 KB |

Word counts and sizes were measured on the 167 files per language in `mindmeld-payloads` at
`a670842`. Earlier days used longer English and shorter Hinglish lists (about 10,500 words).

The answer is not stored as readable text. That stops casual peeking, not a determined person
([known limitations](docs/known-limitations.md)).

**App** ([`app/`](app/)). Flutter, built to WebAssembly. A loading screen written in plain HTML
shows before the engine arrives. A service worker keeps the files the page loaded and today's
puzzle, so the game opens offline afterwards. Progress is stored on the device. Firebase
(anonymous sign-in and Firestore) is used only for Friends: when it is opened, or when someone who
has used it finishes a daily puzzle.

**Switched off today**

| Feature | State |
|---|---|
| Ads and in-app purchases | None, and no code for either. Hints are free of charge, but each one uses a guess |
| Analytics | Off. No site code is set, so nothing is sent ([details](docs/analytics.md)). Firebase Analytics and Crashlytics are not started |
| Reminders and notifications | Off. Nothing sends them |

**Monitors**

| Check | When | What it does |
|---|---|---|
| [Payload monitor](https://github.com/gaurav-gandhi-2411/mindmeld-payloads/blob/main/.github/workflows/monitor.yml) | Hourly | Yesterday's, today's and tomorrow's files load and decode; warns under 14 future days; opens an issue |
| [Daily play check](.github/workflows/daily-play-check.yml) | Daily | Opens the live site in a browser and plays one guess; opens an issue on failure |
| [Puzzle-set reminder](.github/workflows/epoch-runway-reminder.yml) | Daily | Opens one issue before the current puzzle set runs out |

GitHub can run scheduled jobs late. An alert reaches the owner only if GitHub email for issues
is on.

### Payload hosting

Puzzles are served from
[mindmeld-payloads](https://github.com/gaurav-gandhi-2411/mindmeld-payloads) on GitHub Pages
(`payloadBaseUrl` in `app/lib/core/config.dart`). Changes there land by pull request, and its CI
rejects a change to any day a player could already have loaded. New sets are built by its
"Generate puzzle set" workflow. `generator/publish.py` is the older local script, which pushes
straight to `main`.

### Web / PWA

Production is deployed with `./deploy-warmer.ps1`. It builds, runs its checks, boots the build
locally, deploys to Vercel and checks the live site. Rollback and past traps are in the
[runbook](docs/runbook.md). A new domain must be added to Firebase Auth's authorised domains, or
sign-in fails ([setup notes](docs/firebase-setup.md)).

## Results

### Load time

First visit to the live site, measured by the Web speed workflow on a GitHub runner. "Before" is the
median of three visits in [run 52790413069](https://github.com/gaurav-gandhi-2411/mindmeld/actions/runs/52790413069);
"now" is the median of five in [run 53261706679](https://github.com/gaurav-gandhi-2411/mindmeld/actions/runs/53261706679),
2027-01-02, site built from `897e487`.

| Profile | First paint (s), before / now | Playable (s), before / now | Downloaded (KB of 1,024 bytes), before / now |
|---|---|---|---|
| Slow: 1.6 Mbps, 150 ms, 4x CPU, mobile | 21.0 / 0.7 | 25.2 / 25.5 | 4,326 / 4,337 |
| Mid: 9 Mbps, 60 ms, 4x CPU, mobile | 4.7 / 0.4 | 6.1 / 6.7 | 4,322 / 4,337 |
| Desktop: no throttling | 0.9 / 0.1 | 1.1 / 1.3 | 4,323 / 4,337 |

**A runner's CPU is not a phone's, so these numbers compare versions and are not what a player
waits.** They also change from runner to runner: the previous deploy (`f23df87`) took 7.6 s to be
playable on mid in [run 53146157302](https://github.com/gaurav-gandhi-2411/mindmeld/actions/runs/53146157302),
yet on one runner it and `897e487` were equally fast on mid and desktop
([run 53262557676](https://github.com/gaurav-gandhi-2411/mindmeld/actions/runs/53262557676)).
The loading screen made the first paint much earlier. Time to playable did not improve. Earlier size
work is in the [load report](reports/web-load-2026-12-29.md).

Budgets set on 2026-07-30: app code (`main.dart.wasm` and `flutter_bootstrap.js`) at most 3,000 KB,
first paint 1.8 s, blocking time 200 ms, layout shift 0.1. The table above measures first paint and
the whole download, about 4,300 KB. Blocking time and layout shift have not been measured since.

### Hinglish model

Spearman correlation between the model's ranking and near, middle and far words. A model wrote the
near and middle words and the far words were drawn at random; people have not labelled the set independently. Measured on
secrets kept out of training: 73 scenarios from 8 secrets.

| Model | Spearman | 95% interval |
|---|---|---|
| Base (`l3cube-pune/indic-sentence-bert-nli`) | 0.435 | 0.223 to 0.632 |
| Fine-tuned | 0.704 | difference from base +0.130 to +0.412 (paired bootstrap) |

Source: [ship report](generator/evals/finetune/data/ship_decision_report_v3.md).
Read it with two limits. The shipped setup was chosen as the best of the runs scored on this same
test set, so 0.704 is likely optimistic. It also measures the model alone, not today's ranking by
English meaning.

### How hard the puzzles are

Only language models have played them for measurement, no person. In the drafted third set they
met the target in English and missed it in Hinglish (58% and 35% solved, against 75%). See the
[difficulty report](docs/difficulty-report.md).

## Tests and CI

[Unit tests run 52896294072](https://github.com/gaurav-gandhi-2411/mindmeld/actions/runs/52896294072),
`main` at `1df8cde`:

| Suite | Passed | Failed | Skipped |
|---|---|---|---|
| Generator (pytest) | 944 | 0 | 5 |
| App (`flutter test`; `flutter analyze` clean) | 620 | 0 | 0 |

The skips need a local embedding cache or a local judge model. Pull requests also run
[browser tests](.github/workflows/e2e-web.yml) of the full game and the tutorial, in JavaScript
and WebAssembly builds. A [speed check](.github/workflows/web-speed.yml) fails an app change that
makes the first visit clearly slower or larger on the slow or the mid profile: over 15%, or 10% for
time to playable on mid. First paint must also be at least 0.5 s slower, or newly over 3 s on slow.

## Repository layout

| Path | Contents |
|---|---|
| `generator/` | Vocabulary, embeddings, puzzle files, evaluation (`evals/`), tests |
| `app/` | Flutter app |
| `firebase-tests/` | Firestore rule tests, browser and speed checks |
| `scripts/` | Deploy guards, offline worker build, CI helpers |
| `docs/` | Runbook, limitations, specs, privacy |
| `reports/` | Measurements and their data |
| `payloads/` | Local build output (not committed, apart from samples) |

## Documents

- [Known limitations](docs/known-limitations.md)
- [Difficulty report](docs/difficulty-report.md)
- [Current plan and spec](docs/spec-phase-c.md), [original spec](spec.md)
- [Runbook](docs/runbook.md), [analytics](docs/analytics.md), [privacy policy](docs/privacy-policy.md)
- [How the third puzzle set was made](https://github.com/gaurav-gandhi-2411/mindmeld/pull/132) (open draft)
- [How the English names list was checked](reports/english-names/README.md)

## Licence

Code: MIT ([`LICENSE`](LICENSE)). Models and word lists keep their own licences. In particular,
`generator/vocab/en.txt` comes from wordfreq data and is CC-BY-SA-4.0. See
[`THIRD_PARTY.md`](THIRD_PARTY.md).

## LLM usage

I build this with Claude Code, which plans the work and runs separate agents to write code and to
check it. I set the direction and make the product decisions.

Much of the content is model-made and **has not been reviewed by a person**:

- The words and clues of the set being played now and of the drafted third set.
- The added Hinglish vocabulary, the English meanings, and the safety screen of it.
- The list of English names, judged by three models.

The first 68 word pairs are an earlier fixed list; the repo has no record of a person reviewing it. Difficulty figures come from models playing, not
people.
