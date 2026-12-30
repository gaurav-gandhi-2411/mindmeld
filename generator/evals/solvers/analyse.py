from __future__ import annotations

"""
Sample days for Solver B, and summarise simulated games.

    python evals/solvers/analyse.py sample A.jsonl --per-lang 60        (prints days per language)
    python evals/solvers/analyse.py report PAYLOAD_ROOT GAMES.jsonl... [--json OUT]

Sampling: days are sorted by Solver A's difficulty and split in three equal groups; the same number
is drawn from each (seed 42), so easy, middling and hard days are equally present.

A day's difficulty for a solver is its mean number of guesses over the seeds, an unsolved game
counting as MAX_TURNS + 1. Intervals are 95% bootstrap intervals that resample DAYS, because games
on one day are not independent. All numbers describe SIMULATED players, not people.
"""

import argparse
import json
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from game import MAX_TURNS, load_payload  # noqa: E402

BOOTSTRAPS = 5000
FLAG_BELOW = 0.60


def read(paths: list[Path]) -> list[dict]:
    return [json.loads(x) for p in paths for x in p.read_text(encoding="utf-8").splitlines()]


def turns(row: dict) -> int:
    return row["turns"] if row["won"] else MAX_TURNS + 1


def day_table(rows: list[dict]) -> dict[tuple[str, str], dict[str, list[int]]]:
    """{(lang, solver): {date: [turns per seed]}}"""
    out: dict[tuple[str, str], dict[str, list[int]]] = defaultdict(lambda: defaultdict(list))
    for r in rows:
        out[r["lang"], r["solver"]][r["date"]].append(turns(r))
    return out


def average_ranks(x: np.ndarray) -> np.ndarray:
    _, inverse, counts = np.unique(x, return_inverse=True, return_counts=True)
    ends = np.cumsum(counts)
    return (ends - (counts - 1) / 2)[inverse]


def spearman(a: np.ndarray, b: np.ndarray) -> float:
    ra, rb = average_ranks(a), average_ranks(b)
    if ra.std() == 0 or rb.std() == 0:
        return float("nan")
    return float(np.corrcoef(ra, rb)[0, 1])


def interval(statistic, n: int) -> list[float]:
    rng = np.random.default_rng(42)
    draws = [statistic(rng.integers(0, n, n)) for _ in range(BOOTSTRAPS)]
    return [round(float(v), 3) for v in np.nanpercentile(draws, [2.5, 97.5])]


def sample(rows: list[dict], per_lang: int) -> dict[str, list[str]]:
    rng = np.random.default_rng(42)
    picked = {}
    for (lang, _), days in sorted(day_table(rows).items()):
        ordered = sorted(days, key=lambda d: (np.mean(days[d]), d))
        chosen: list[str] = []
        for group in np.array_split(np.array(ordered), 3):
            chosen += rng.choice(group, per_lang // 3, replace=False).tolist()
        picked[lang] = sorted(chosen)
    return picked


def report(rows: list[dict], root: Path) -> dict:
    table = day_table(rows)
    out: dict = {"label": "SIMULATED players, not people", "solvers": {}, "agreement": {}}
    for (lang, solver), days in sorted(table.items()):
        dates = sorted(days)
        limits = np.array([load_payload(root, lang, d)["maxGuesses"] for d in dates])
        rate = np.array(
            [np.mean([t <= k for t in days[d]]) for d, k in zip(dates, limits, strict=True)]
        )
        wins = [t for d in dates for t in days[d] if t <= MAX_TURNS]
        out["solvers"][f"{lang} {solver}"] = {
            "days": len(dates),
            "games": sum(len(v) for v in days.values()),
            "solve_rate_within_limit": round(float(rate.mean()), 3),
            "ci95": interval(lambda i, r=rate: r[i].mean(), len(dates)),
            "solve_rate_within_20": round(len(wins) / sum(len(v) for v in days.values()), 3),
            "guesses_to_win_p25_50_75": [float(v) for v in np.percentile(wins, [25, 50, 75])],
            "days_below_60pct": [d for d, r in zip(dates, rate, strict=True) if r < FLAG_BELOW],
        }
    for lang in sorted({k[0] for k in table}):
        names = sorted(s for la, s in table if la == lang)
        for i, a in enumerate(names):
            for b in names[i + 1 :]:
                da, db = table[lang, a], table[lang, b]
                both = sorted(set(da) & set(db))
                x = np.array([np.mean(da[d]) for d in both])
                y = np.array([np.mean(db[d]) for d in both])
                out["agreement"][f"{lang} {a} vs {b}"] = {
                    "days": len(both),
                    "spearman": round(spearman(x, y), 3),
                    "ci95": interval(lambda j, x=x, y=y: spearman(x[j], y[j]), len(both)),
                }
    return out


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("action", choices=["sample", "report"])
    ap.add_argument("paths", type=Path, nargs="+")
    ap.add_argument("--per-lang", type=int, default=60)
    ap.add_argument("--json", type=Path)
    args = ap.parse_args()
    if args.action == "sample":
        result = sample(read(args.paths), args.per_lang)
    else:
        result = report(read(args.paths[1:]), args.paths[0])
    text = json.dumps(result, indent=1, ensure_ascii=False)
    print(text)
    if args.json:
        args.json.write_text(text + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
