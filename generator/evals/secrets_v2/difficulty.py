from __future__ import annotations

"""Difficulty profile of secret pairs under the game's own similarity models.

For each pair and each edition (en: all-MiniLM-L6-v2 on the 55k en vocab; hi-en: the
fine-tuned hinglish-relatedness-sbert on the hi-en vocab, with the same Devanagari input
patch build.py applies), compute the cosine similarity of the secret's 10th and 1000th
nearest vocab words. These mirror what the player experiences: s@1000 is where the hint
ladder starts (config.HINT_RANKS[0]); s@10 is how tight the final neighbourhood is. Words
missing from a vocab are reported as such (they cannot be secrets: schedule.validate_schedule
would reject them).

usage (from generator/, in its uv venv):
    python evals/secrets_v2/difficulty.py <pairs.json> <out.json>
pairs.json: list of {"en": ..., "hi": ...}
"""

import json
import sys
from pathlib import Path

import numpy as np

GEN = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(GEN))

from embeddings import embed_vocab  # noqa: E402
from vocab import apply_devanagari_patch, load_en_vocab, load_hien_vocab  # noqa: E402

RANKS = (10, 1000)


def profile(vocab: list[str], matrix: np.ndarray, word: str) -> dict[str, float] | None:
    idx = {w: i for i, w in enumerate(vocab)}.get(word)
    if idx is None:
        return None
    sims = matrix @ matrix[idx]
    order = np.argsort(-sims, kind="stable")  # rank 1 == the word itself
    return {f"s{r}": round(float(sims[order[r]]), 4) for r in RANKS}


def main() -> None:
    pairs = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    en_vocab = load_en_vocab()
    en_m = embed_vocab(en_vocab, "en", show_progress=False)
    hi_vocab = load_hien_vocab()
    hi_m = embed_vocab(apply_devanagari_patch(hi_vocab), "hi-en", show_progress=False)
    out = []
    for p in pairs:
        out.append({
            "en": p["en"], "hi": p["hi"],
            "en_profile": profile(en_vocab, en_m, p["en"]),
            "hi_profile": profile(hi_vocab, hi_m, p["hi"]),
        })
    Path(sys.argv[2]).write_text(json.dumps(out, indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"profiled {len(out)} pairs -> {sys.argv[2]}")


if __name__ == "__main__":
    main()
