from __future__ import annotations

"""
Choose Solver A's settings on already-played puzzles.

    python evals/solvers/tune_a.py PAYLOAD_ROOT LANG --cache DIR --days d1,d2,...

Prints the solve rate for each setting. There is no data from real players yet, so choose the one
whose rate matches the language models on the same days (solver_b_local.py). Use only epoch-1 days
here, never days whose difficulty is being reported.
"""

import argparse
import itertools
import sys
from datetime import date
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from game import MAX_TURNS, Game, load_payload  # noqa: E402
from solver_a import (  # noqa: E402
    CONSIDERED,
    REFERENCE,
    Closeness,
    game_vectors,
    play,
)

from config import EPOCH2_START  # noqa: E402

CLUE_TEMPS = (0.03,)
COMMONS = (0.4,)
SIGMAS = (0.04, 0.06, 0.08, 0.1, 0.12, 0.14)
SEEDS = (1, 2, 3)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("root", type=Path)
    ap.add_argument("lang", choices=["en", "hi-en"])
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--days", required=True)
    args = ap.parse_args()
    days = args.days.split(",")
    if any(date.fromisoformat(d) >= EPOCH2_START for d in days):
        ap.error("tune only on epoch-1 days")
    payloads = [load_payload(args.root, args.lang, d) for d in days]
    words, common, m, clue_m = game_vectors(args.lang, [p["clue"] for p in payloads], args.cache)
    ref = np.random.default_rng(42).choice(len(words), min(REFERENCE, len(words)), replace=False)
    results = []
    for temp, weight in itertools.product(CLUE_TEMPS, COMMONS):
        score = dict.fromkeys(SIGMAS, 0)
        total = dict.fromkeys(SIGMAS, 0)
        for i, (day, payload) in enumerate(zip(days, payloads, strict=True)):
            prior = (m @ clue_m[i]) / temp - weight * np.log(common)
            idx = np.argsort(-prior, kind="stable")[:CONSIDERED]
            closeness = Closeness(m, idx, ref)
            near = [words[j] for j in idx]
            for sigma, seed in itertools.product(SIGMAS, SEEDS):
                game = Game(payload)
                rng = np.random.default_rng([42, seed, date.fromisoformat(day).toordinal()])
                play(game, near, closeness, prior[idx], rng, sigma)
                turns = len(game.guesses) if game.won else MAX_TURNS + 1
                score[sigma] += turns <= payload["maxGuesses"]
                total[sigma] += turns
        games = len(days) * len(SEEDS)
        for sigma in SIGMAS:
            results.append((score[sigma] / games, -total[sigma] / games, temp, weight, sigma))
    for rate, turns, temp, weight, sigma in sorted(results, reverse=True):
        print(
            f"{args.lang} clue_temp={temp} common={weight} sigma={sigma}: "
            f"solved {rate:.0%}, {-turns:.1f} guesses (unsolved = {MAX_TURNS + 1})"
        )


if __name__ == "__main__":
    main()
