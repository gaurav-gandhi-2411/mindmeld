from __future__ import annotations

"""
Solver B, local models: a language model plays from the clue and the feedback on its own guesses.

    python evals/solvers/solver_b_local.py PAYLOAD_ROOT LANG MODEL OUT.jsonl --days d1,...

Resumes: games already in OUT are skipped. SIMULATED players, not people.
"""

import argparse
import json
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from game import Game, load_payload  # noqa: E402

# Not "localhost": on Windows that tries IPv6 first and adds two seconds to every call.
OLLAMA = "http://127.0.0.1:11434/api/chat"
TEMPERATURE = 0.7
RETRIES = 11  # rejected or repeated words allowed per turn before the game is abandoned
HOTTER = 0.15  # added per retry: at a fixed temperature a model repeats the same rejected word

RULES = """You are playing a word-guessing game. There is one secret word: an everyday
{kind}.
You get a clue. After each guess you see how close its MEANING is to the secret word:
#rank (1 is the secret word, lower is closer), a heat label (Freezing, Cold, Warm, Hot, Scorching)
and a closeness percentage. Spelling does not matter, only meaning.
Use the clue and the feedback. If guesses are far, try a different idea. If one is close, try words
related to it. Never repeat a word.{extra}
Answer with one single word and nothing else."""
# Until 2026-12-30 the Hinglish prompt only said that most answers are Hindi, and the models kept
# naming the answer in English, which does not win. "loose" repeats those runs.
HINDI_PROMPTS = {
    "loose": (
        "Hindi word written in English letters (Hinglish), or an English word used in India",
        """
Most answers are Hindi words typed in English letters, like paani or mausam. If an English word is
very close, the answer may be the Hindi word for it.""",
        "one word",
    ),
    "hindi": (
        "Hindi word written in English letters (Hinglish)",
        """
Every guess must be a Hindi word typed in English letters, the way people in India chat: mausam,
not weather; kapda, not cloth. Think of the thing, then give its everyday Hindi name. Never answer
with the English name when Hindi has its own word. If an English word is already very close, the
answer is the Hindi word for it. Only things with no Hindi name of their own, like internet, keep
the English word.""",
        "one Hindi word in English letters",
    ),
}


def ask(model: str, messages: list[dict], seed: int, temperature: float = TEMPERATURE) -> str:
    body = {
        "model": model,
        "messages": messages,
        "stream": False,
        "options": {"temperature": temperature, "seed": seed, "num_predict": 24, "num_ctx": 2048},
    }
    if model.startswith("qwen3"):
        body["think"] = False
    request = urllib.request.Request(  # noqa: S310 - fixed local address
        OLLAMA, json.dumps(body).encode(), {"Content-Type": "application/json"}
    )
    for wait in (10, 30, 60, None):  # the server fails to load a model when memory is short
        try:
            with urllib.request.urlopen(request, timeout=180) as r:  # noqa: S310
                return json.load(r)["message"]["content"]
        except urllib.error.HTTPError as error:
            if wait is None or error.code < 500:
                raise
            time.sleep(wait)
    raise AssertionError("unreachable")


def prompt(game: Game, clue: str, bad: list[str], ask_for: str = "one word") -> str:
    lines = [f"Clue: {clue}"]
    if game.guesses:
        lines.append("Your guesses so far, closest first:")
        lines += [game.line(w, r) for w, r in sorted(game.guesses, key=lambda x: x[1])]
    if bad:
        lines.append("Not accepted (unknown or repeated), do not use: " + ", ".join(bad))
    lines.append(f"Your next guess ({ask_for}):")
    return "\n".join(lines)


def play(
    game: Game, clue: str, lang: str, model: str, seed: int, hindi_prompt: str = "hindi"
) -> bool:
    """Play to the end. Returns False when the model could not produce an accepted word."""
    kind, extra, ask_for = "English word", "", "one word"
    if lang == "hi-en":
        kind, extra, ask_for = HINDI_PROMPTS[hindi_prompt]
    system = {"role": "system", "content": RULES.format(kind=kind, extra=extra)}
    while not game.over:
        for attempt in range(RETRIES + 1):
            user = {"role": "user", "content": prompt(game, clue, game.rejected[-12:], ask_for)}
            call_seed = seed * 10_000 + len(game.guesses) * 100 + attempt
            answer = ask(model, [system, user], call_seed, TEMPERATURE + HOTTER * attempt)
            words = re.findall(r"[A-Za-z]+", answer)
            if words and game.guess(words[0]) is not None:
                break
        else:
            return False
    return True


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("root", type=Path)
    ap.add_argument("lang", choices=["en", "hi-en"])
    ap.add_argument("model")
    ap.add_argument("out", type=Path)
    ap.add_argument("--days", required=True)
    ap.add_argument("--seeds", default="1,2,3")
    ap.add_argument("--hindi-prompt", choices=list(HINDI_PROMPTS), default="hindi")
    args = ap.parse_args()
    done = set()
    if args.out.exists():
        rows = map(json.loads, args.out.read_text(encoding="utf-8").splitlines())
        done = {(r["date"], r["seed"]) for r in rows}
    for seed in map(int, args.seeds.split(",")):
        for day in args.days.split(","):
            if (day, seed) in done:
                continue
            payload = load_payload(args.root, args.lang, day)
            game = Game(payload)
            finished = play(game, payload["clue"], args.lang, args.model, seed, args.hindi_prompt)
            row = {"solver": args.model, "lang": args.lang, "date": day, "seed": seed}
            row |= {"won": game.won, "turns": len(game.guesses), "stuck": not finished}
            if args.lang == "hi-en":
                row["prompt"] = args.hindi_prompt
            row |= {"guesses": game.guesses, "rejected": len(game.rejected)}
            with args.out.open("a", encoding="utf-8", newline="\n") as f:
                f.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
