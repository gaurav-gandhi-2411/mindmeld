from __future__ import annotations

"""
How often do an answer's nearest words match its spelling rather than its meaning?

    python evals/solvers/spelling_neighbours.py NEIGHBOURS.json LANG --cache DIR [--json OUT]

NEIGHBOURS.json maps a date to {"secret": ..., "top50": [...]}. A neighbour counts as a lookalike
when its spelling is close to the answer's AND a second model (solver_a's, not the game's) puts it
outside the nearest FAR share of the vocabulary. The second model also sees spelling to a degree,
so the count is a lower bound.
"""

import argparse
import json
import sys
from difflib import SequenceMatcher
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from solver_a import embed, vocabulary  # noqa: E402

CLOSE_SPELLING = 0.6
FAR = 0.02
FLAG_TOP10 = 3


def similar_spelling(a: str, b: str) -> bool:
    return a[:3] == b[:3] or SequenceMatcher(None, a, b, autojunk=False).ratio() >= CLOSE_SPELLING


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("neighbours", type=Path)
    ap.add_argument("lang", choices=["en", "hi-en"])
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--json", type=Path)
    args = ap.parse_args()
    words, texts, _ = vocabulary(args.lang)
    row = {w: i for i, w in enumerate(words)}
    m = embed(texts, args.cache)
    out = {}
    for day, x in json.loads(args.neighbours.read_text(encoding="utf-8")).items():
        sims = m @ m[row[x["secret"]]]
        cut = np.quantile(sims, 1 - FAR)
        fakes = [
            (i, w)
            for i, w in enumerate(x["top50"], 2)
            if similar_spelling(w, x["secret"]) and sims[row[w]] < cut
        ]
        out[day] = {
            "secret": x["secret"],
            "lookalikes_top10": [w for r, w in fakes if r <= 11],
            "lookalikes_top50": len(fakes),
        }
    flagged = {d: v for d, v in out.items() if len(v["lookalikes_top10"]) >= FLAG_TOP10}
    any10 = sum(bool(v["lookalikes_top10"]) for v in out.values())
    mean50 = np.mean([v["lookalikes_top50"] for v in out.values()])
    print(f"{args.lang}: {len(out)} days, {any10} with a lookalike in the 10 nearest words,")
    print(f"  {len(flagged)} with {FLAG_TOP10} or more, mean {mean50:.1f} lookalikes in 50")
    for d, v in sorted(flagged.items(), key=lambda kv: -len(kv[1]["lookalikes_top10"])):
        print(" ", d, v["secret"], v["lookalikes_top10"], v["lookalikes_top50"])
    if args.json:
        text = json.dumps(out, ensure_ascii=False, indent=1) + "\n"
        args.json.write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
