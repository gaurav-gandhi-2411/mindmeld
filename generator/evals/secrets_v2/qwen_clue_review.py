from __future__ import annotations

"""Second-family review of the epoch-2 clues: local qwen2.5:7b via Ollama ($0).

usage (from generator/): python evals/secrets_v2/qwen_clue_review.py <out.json>
Reads vocab/secrets_{lang}_v2.txt + vocab/clues-{lang}-v2.txt. For every (secret, clue) asks
whether the clue (a) points toward the secret's meaning, (b) is family-friendly and not divisive,
(c) does not give the answer away outright. Temperature 0, seed 42, one call per clue, checkpointed.
A clue passes only if all three hold; failures are rewritten by the clue author and re-reviewed.
"""

import json
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
sys.path.insert(0, str(Path(__file__).resolve().parent))

from clues import load_clues, v2_clues_path  # noqa: E402
from ollama_common import generate, thermal_pause  # noqa: E402
from schedule import load_schedule, v2_schedule_path  # noqa: E402

PROMPT = """You review clues for a daily word-guessing game. Players try to find a hidden SECRET
word; the clue frames its domain without naming it. {edition}

SECRET: {secret}
CLUE: {clue}

Answer three questions with true or false:
- points_to_secret: a player who reads the clue would look in the right region of meaning (the
  clue is about the secret, even if indirectly or playfully).
- family_friendly: nothing violent, sexual, hateful, or politically or religiously divisive.
- not_giveaway: the clue does not state the answer outright or near-verbatim.

Reply with JSON only: {{"points_to_secret": bool, "family_friendly": bool, "not_giveaway": bool}}"""

EDITION = {
    "en": "This is the English edition.",
    "hi-en": "This is the Hinglish edition: the secret is a romanized Hindi word (or an English "
    "loanword used as-is in India); the clue is in English, written for an Indian player.",
}
KEYS = ("points_to_secret", "family_friendly", "not_giveaway")


def canonical(v: dict) -> dict:
    """Map qwen's keys onto KEYS by prefix. qwen2.5:7b sometimes corrupts a key mid-token
    (observed: "family_f Friendly"), which is a decoding artefact, not a verdict."""
    out = {}
    for k, val in v.items():
        n = re.sub(r"[^a-z]", "", k.lower())
        for key, prefix in (("points_to_secret", "points"), ("family_friendly", "family"),
                            ("not_giveaway", "not")):
            if n.startswith(prefix) and isinstance(val, bool):
                out[key] = val
    return out


def main() -> None:
    out = Path(sys.argv[1])
    res: dict = json.loads(out.read_text(encoding="utf-8")) if out.exists() else {}
    for lang in ("en", "hi-en"):
        secrets = load_schedule(lang, v2_schedule_path(lang))
        clue_list = load_clues(lang, v2_clues_path(lang))
        for i, (s, c) in enumerate(zip(secrets, clue_list, strict=True)):
            key = f"{lang}|{i}"
            if (key in res and res[key].get("clue") == c and "ok" in res[key]
                    and not res[key].get("unparsed")):
                continue
            if i % 10 == 0:
                thermal_pause()
            verdict = None
            for _ in range(3):
                try:
                    raw = generate(PROMPT.format(edition=EDITION[lang], secret=s, clue=c),
                                   temperature=0.0, num_ctx=2048)
                    v = canonical(json.loads(raw))
                    if all(isinstance(v.get(k), bool) for k in KEYS):
                        verdict = {k: v[k] for k in KEYS}
                        break
                except (json.JSONDecodeError, OSError, ValueError):
                    continue
            res[key] = {"secret": s, "clue": c, **(verdict or {"unparsed": True}),
                        "ok": bool(verdict) and all(verdict.values())}
            out.write_text(json.dumps(res, indent=1, ensure_ascii=False), encoding="utf-8")
            time.sleep(0.5)
        print(f"{lang}: {sum(1 for k, v in res.items() if k.startswith(lang + '|') and v['ok'])}"
              f"/{len(secrets)} ok", flush=True)
    bad = {k: v for k, v in res.items() if not v["ok"]}
    print(json.dumps(bad, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()
