from __future__ import annotations

"""
Solver B, Claude: play many games side by side, one guess per open game per round.

    python evals/solvers/play_batch.py start  STATE.json PAYLOAD_ROOT LANG SEED --days d1,d2,...
    python evals/solvers/play_batch.py show   STATE.json
    python evals/solvers/play_batch.py submit STATE.json GUESSES.tsv     (game number<TAB>word)
    python evals/solvers/play_batch.py export STATE.json OUT.jsonl

`show` and `submit` print only what a player would see: clues and feedback on past guesses. Game
numbers are shuffled per seed and dates are never printed. SIMULATED players, not people.
"""

import argparse
import json
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from game import Game, load_payload  # noqa: E402


def load(state: dict) -> list[Game]:
    games = []
    for g in state["games"]:
        payload = load_payload(Path(state["root"]), state["lang"], g["date"])
        games.append(Game(payload, [tuple(x) for x in g["guesses"]], g["rejected"]))
    return games


def show(games: list[Game]) -> None:
    open_ = [i for i, g in enumerate(games) if not g.over]
    print(f"open {len(open_)}, won {sum(g.won for g in games)}, of {len(games)}")
    for i in open_:
        g = games[i]
        seen = " | ".join(g.line(w, r) for w, r in sorted(g.guesses, key=lambda x: x[1])[:8])
        bad = f" | not accepted: {', '.join(g.rejected[-4:])}" if g.rejected else ""
        print(f"[{i}] turn {len(g.guesses) + 1}. {g.payload['clue']} || {seen}{bad}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("action", choices=["start", "show", "submit", "export"])
    ap.add_argument("state", type=Path)
    ap.add_argument("rest", nargs="*")
    ap.add_argument("--days")
    args = ap.parse_args()
    if args.action == "start":
        root, lang, seed = args.rest
        days = args.days.split(",")
        random.Random(int(seed)).shuffle(days)
        games = [{"date": d, "guesses": [], "rejected": []} for d in days]
        state = {"root": root, "lang": lang, "seed": int(seed), "games": games}
    else:
        state = json.loads(args.state.read_text(encoding="utf-8"))
    games = load(state)
    if args.action == "submit":
        for row in Path(args.rest[0]).read_text(encoding="utf-8").splitlines():
            number, _, word = row.partition("\t")
            if number.strip().isdigit() and word.strip() and not games[int(number)].over:
                games[int(number)].guess(word)
        for g, game in zip(state["games"], games, strict=True):
            g["guesses"], g["rejected"] = game.guesses, game.rejected
    if args.action == "export":
        with Path(args.rest[0]).open("w", encoding="utf-8", newline="\n") as f:
            for g, game in zip(state["games"], games, strict=True):
                row = {"solver": "claude", "lang": state["lang"], "date": g["date"]}
                row |= {"seed": state["seed"], "won": game.won, "turns": len(game.guesses)}
                row |= {"stuck": not game.over, "guesses": game.guesses}
                f.write(
                    json.dumps(row | {"rejected": len(game.rejected)}, ensure_ascii=False) + "\n"
                )
        return
    args.state.write_text(json.dumps(state, ensure_ascii=False), encoding="utf-8")
    show(games)


if __name__ == "__main__":
    main()
