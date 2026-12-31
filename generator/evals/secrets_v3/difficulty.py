from __future__ import annotations

"""
Difficulty of every item as the game ranks today: English against the word, Hinglish against its
English meaning.

    python evals/secrets_v3/difficulty.py     (from generator/; writes difficulty.json)
"""

import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from embeddings import answer_vectors, embed_vocab  # noqa: E402
from vocab import apply_devanagari_patch, load_en_vocab, load_hien_vocab  # noqa: E402

HERE = Path(__file__).resolve().parents[3] / "reports/warmer-secrets-v3/data"
items = json.loads((HERE / "items.json").read_text(encoding="utf-8"))
ev, hv = load_en_vocab(), load_hien_vocab()
em = embed_vocab(ev, "en", show_progress=False)
hm = embed_vocab(apply_devanagari_patch(hv), "hi-en", show_progress=False)
known = answer_vectors("hi-en")
fresh = [i for i in items if i["hi"] not in known]
known |= dict(
    zip(
        [i["hi"] for i in fresh],
        embed_vocab([i["en"] for i in fresh], "hi-en", show_progress=False),
        strict=True,
    )
)
ei = {w: n for n, w in enumerate(ev)}


def prof(m, vs):
    s = -np.partition(-(m @ np.stack(vs).T), (10, 1000), axis=0)
    return [
        {"s10": round(float(a), 4), "s1000": round(float(b), 4)}
        for a, b in zip(s[10], s[1000], strict=True)
    ]


en_p = prof(em, [em[ei[i["en"]]] for i in items])
hi_p = prof(hm, [known[i["hi"]] for i in items])
out = {i["id"]: {"en": a, "hi": b} for i, a, b in zip(items, en_p, hi_p, strict=True)}
(HERE / "difficulty.json").write_text(json.dumps(out), encoding="utf-8")
print("profiled", len(out))
