from __future__ import annotations

"""
Solver A: a player who reasons with the game's own embedding model, imprecisely.

    python evals/solvers/solver_a.py PAYLOAD_ROOT LANG OUT.jsonl --cache DIR --days d1,d2,...

The clue brings CONSIDERED words to mind, common ones first. After each guess it prefers words that
would have given a similar closeness. SIGMA is how imprecisely it judges closeness: near zero, it
would work out the answer almost mechanically, because it shares the game's idea of meaning.

SIMULATED, and its LEVEL is not evidence: SIGMA is set (tune_a.py, epoch-1 puzzles only) so that it
solves as many puzzles as the language models do. What it adds is which days are harder than others.

Tried first and dropped: the same player with a different embedding model (bge-m3). At its best it
solved 28% of 20 epoch-1 puzzles in English and 13% in Hinglish, 3 seeds each.
"""

import argparse
import hashlib
import json
import sys
import time
import urllib.error
import urllib.request
from datetime import date
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
from game import Game, load_payload  # noqa: E402

import embeddings  # noqa: E402
from payload import decode_secret  # noqa: E402
from vocab import (  # noqa: E402
    apply_devanagari_patch,
    load_en_vocab,
    load_hien_vocab,
    load_hindi_frequency,
    parse_hinglish_file,
)

BELIEF_MODEL = "bge-m3"
# Not "localhost": on Windows that tries IPv6 first and adds two seconds to every call.
OLLAMA = "http://127.0.0.1:11434/api/embed"
PART = 4096  # texts per saved file
BATCH = 64  # Ollama 400s on 256: its model process crashes and restarts
CONSIDERED = 8000  # words the clue brings to mind; at 4000 the answer was missing on 12% of days
REFERENCE = 8000  # sample used to estimate ranks in the whole vocabulary
CLUE_TEMP = 0.03
# Closest to the mean solve rate of gemma2:9b and llama3.1:8b on the same 20 epoch-1 puzzles:
# en 85% against 83%, hi-en 45% against 40%.
SIGMA = {"en": 0.08, "hi-en": 0.12}
CURATED_RANK = 2000
COMMON = 0.3  # how strongly it prefers common words


def vocabulary(lang: str) -> tuple[list[str], list[str], np.ndarray]:
    """Return (words, text to embed, commonness rank). Hindi is embedded from Devanagari."""
    if lang == "en":
        words = load_en_vocab()
        return words, words, np.arange(1, len(words) + 1)
    words = load_hien_vocab()
    deva = load_hindi_frequency() | dict(parse_hinglish_file())
    english = {w: i for i, w in enumerate(load_en_vocab(), 1)}
    hindi = {w: i for i, w in enumerate(load_hindi_frequency(), 1)}
    # Every Hinglish answer is a curated word and those have no frequency rank, so they get a
    # middling one: ranking them as most common would point the player at the answers.
    curated = {w for w, _ in parse_hinglish_file()}
    common = [
        CURATED_RANK if w in curated else hindi.get(w) or english.get(w, len(words)) for w in words
    ]
    return words, [deva.get(w) or w for w in words], np.asarray(common)


def _embed_batch(texts: list[str]) -> np.ndarray:
    body = json.dumps({"model": BELIEF_MODEL, "input": texts}).encode()
    request = urllib.request.Request(  # noqa: S310 - fixed local address
        OLLAMA, body, {"Content-Type": "application/json"}
    )
    for attempt in range(5):
        try:
            with urllib.request.urlopen(request, timeout=300) as r:  # noqa: S310
                m = np.asarray(json.load(r)["embeddings"], dtype=np.float32)
            return m / np.linalg.norm(m, axis=1, keepdims=True)
        except urllib.error.HTTPError:
            if attempt == 4:
                raise
            time.sleep(3)
    raise AssertionError("unreachable")


def embed(texts: list[str], cache: Path) -> np.ndarray:
    """Embed `texts`. Vectors are kept per text in `cache`, so a stopped run resumes."""
    cache.mkdir(parents=True, exist_ok=True)
    row: dict[str, tuple[int, int]] = {}
    parts: list[np.ndarray] = []

    def add(names: list[str], vectors: np.ndarray) -> None:
        row.update({t: (len(parts), i) for i, t in enumerate(names)})
        parts.append(vectors)

    for path in sorted(cache.glob("part-*.npz")):
        with np.load(path) as z:
            add(json.loads(str(z["texts"])), z["vectors"])
    todo = [t for t in dict.fromkeys(texts) if t not in row]
    for i in range(0, len(todo), PART):
        chunk = todo[i : i + PART]
        batches = [_embed_batch(chunk[j : j + BATCH]) for j in range(0, len(chunk), BATCH)]
        vectors = np.concatenate(batches)
        key = hashlib.sha256("\n".join([BELIEF_MODEL, *chunk]).encode()).hexdigest()[:16]
        np.savez(cache / f"part-{key}.npz", texts=json.dumps(chunk), vectors=vectors)
        add(chunk, vectors)
    return np.stack([parts[p][i] for p, i in (row[t] for t in texts)])


def game_vectors(
    lang: str, clues: list[str], cache: Path
) -> tuple[list[str], np.ndarray, np.ndarray, np.ndarray]:
    """Return (words, commonness, word vectors, clue vectors) from the game's embedding model."""
    embeddings.CACHE_DIR = cache
    words, _, common = vocabulary(lang)
    texts = apply_devanagari_patch(words) if lang == "hi-en" else words
    return (
        words,
        common,
        embeddings.embed_vocab(texts, lang, show_progress=False),
        embeddings.embed_vocab(clues, lang, show_progress=False),
    )


class Closeness:
    """How close each guess would look, for every word that might be the answer.

    column(g)[c] is the closeness of guess idx[g] if idx[c] were the answer, on the log-rank scale.
    Columns are computed when a word is guessed: a game needs about ten of the 8,000.
    """

    def __init__(self, m: np.ndarray, idx: np.ndarray, ref: np.ndarray) -> None:
        self.n = len(m)
        self.scale = len(m) / len(ref)
        self.own = m[idx] @ m[idx].T
        self.sample = m[idx] @ m[ref].T
        self.known: dict[int, np.ndarray] = {}

    def column(self, g: int) -> np.ndarray:
        if g not in self.known:
            sim = self.own[:, [g]]
            rank = np.maximum(
                1 + (self.own > sim).sum(axis=1), (self.sample > sim).sum(axis=1) * self.scale
            )
            rank[g] = 1
            self.known[g] = 1 - np.log(rank) / np.log(self.n)
        return self.known[g]


def play(
    game: Game,
    words: list[str],
    closeness: Closeness,
    prior: np.ndarray,
    rng: np.random.Generator,
    sigma: float,
) -> None:
    score = prior
    open_ = np.ones(len(words), dtype=bool)
    while not game.over and open_.any():
        logits = np.where(open_, score, -np.inf)
        p = np.exp(logits - logits.max())
        g = int(rng.choice(len(words), p=p / p.sum()))
        open_[g] = False
        rank = game.guess(words[g])
        if rank is None:
            continue
        seen = 1 - np.log(rank) / np.log(game.n)
        score = score - (closeness.column(g) - seen) ** 2 / (2 * sigma**2)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("root", type=Path)
    ap.add_argument("lang", choices=["en", "hi-en"])
    ap.add_argument("out", type=Path)
    ap.add_argument("--days", required=True)
    ap.add_argument("--seeds", default="1,2,3")
    ap.add_argument("--cache", type=Path, required=True)
    ap.add_argument("--clue-temp", type=float, default=CLUE_TEMP)
    ap.add_argument("--sigma", type=float, help="default: SIGMA for the language")
    ap.add_argument("--common", type=float, default=COMMON)
    args = ap.parse_args()
    days = args.days.split(",")
    payloads = [load_payload(args.root, args.lang, d) for d in days]
    words, common, m, clue_m = game_vectors(args.lang, [p["clue"] for p in payloads], args.cache)
    ref = np.random.default_rng(42).choice(len(words), min(REFERENCE, len(words)), replace=False)
    with args.out.open("w", encoding="utf-8", newline="\n") as f:
        for i, (day, payload) in enumerate(zip(days, payloads, strict=True)):
            prior = (m @ clue_m[i]) / args.clue_temp - args.common * np.log(common)
            idx = np.argsort(-prior, kind="stable")[:CONSIDERED]
            closeness = Closeness(m, idx, ref)
            near = [words[j] for j in idx]
            for seed in map(int, args.seeds.split(",")):
                game = Game(payload)
                rng = np.random.default_rng([42, seed, date.fromisoformat(day).toordinal()])
                play(game, near, closeness, prior[idx], rng, args.sigma or SIGMA[args.lang])
                row = {"solver": "A", "lang": args.lang, "date": day, "seed": seed}
                row |= {"won": game.won, "turns": len(game.guesses), "guesses": game.guesses}
                row["answer_considered"] = decode_secret(payload) in near
                f.write(json.dumps(row, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
