from __future__ import annotations

"""Write the epoch-2 secret files from select_pairs.py's selected.json.

usage (from generator/): python evals/secrets_v2/write_schedule.py <selected.json>
Writes vocab/secrets_en_v2.txt and vocab/secrets_hi-en_v2.txt, line N paired across files,
in selected.json's (seed-42) order. Line 1 is the secret for config.EPOCH2_START.
"""

import json
import sys
from pathlib import Path

GEN = Path(__file__).resolve().parents[2]

HEADER = """# {title} -- schedule EPOCH 2 (config.EPOCH2_START = 2026-12-18), one word per line
# Line N paired with {other} line N (same concept, culturally tuned per edition).
# MODEL-GENERATED, NOT HUMAN-CURATED: {n} pairs proposed by two model families (Claude via
# Claude Max, and qwen2.5:7b run locally through Ollama), each blind to the other, rated
# independently by both families on evals/secrets_v2/RUBRIC.md (v2), kept only where BOTH
# accepted, then filtered by the game's own validators (vocab, blocklists, no repeat of any
# epoch-1 secret, no spelling-variant duplicates, s@10/s@1000 inside the epoch-1 range).
# Owner-approved process (GG decision A, 2026-12-18); no human reviewed individual words.
# Method: generator/evals/secrets_v2/README.md. Ratings, stats: reports/warmer-secrets-v2/data/.
"""


def main() -> None:
    sel = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    n = len(sel)
    vocab = GEN / "vocab"
    (vocab / "secrets_en_v2.txt").write_text(
        HEADER.format(title="English secret-word schedule", other="secrets_hi-en_v2.txt", n=n)
        + "\n".join(p["en"] for p in sel) + "\n", encoding="utf-8", newline="\n")
    (vocab / "secrets_hi-en_v2.txt").write_text(
        HEADER.format(title="Hinglish (romanized Hindi) secret-word schedule",
                      other="secrets_en_v2.txt", n=n)
        + "\n".join(p["hi"] for p in sel) + "\n", encoding="utf-8", newline="\n")
    print(f"wrote {n} pairs")


if __name__ == "__main__":
    main()
