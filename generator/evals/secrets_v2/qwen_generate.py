from __future__ import annotations

"""Local-model family: generate candidate secret pairs with qwen2.5:7b (Ollama), blind to
the Claude family's candidates and to every rating.

usage: python qwen_generate.py <brief.md> <hinglish_pairs.tsv> <existing.json> <out.json>
                               [--target 130] [--batch 25] [--max-attempts 20] [--resume]

Each batch sees the brief, the allowed Hinglish vocabulary, the existing schedule, and this
model's OWN earlier picks (to avoid repeats) -- never the other family's. Mechanical checks
(format, vocab membership, duplicates, existing words) drop bad items; judgement is left to
the raters.
"""

import json
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from ollama_common import generate, thermal_pause  # noqa: E402

WORD_RE = re.compile(r"^[a-z]{3,15}$")


def main() -> None:
    brief, tsv, existing_p, out_p = (Path(a) for a in sys.argv[1:5])
    target = int(sys.argv[sys.argv.index("--target") + 1]) if "--target" in sys.argv else 130
    batch = int(sys.argv[sys.argv.index("--batch") + 1]) if "--batch" in sys.argv else 25
    hi_words = {ln.split("\t")[0] for ln in tsv.read_text(encoding="utf-8").splitlines() if ln}
    existing = json.loads(existing_p.read_text(encoding="utf-8"))
    used_en, used_hi = set(existing["en"]), set(existing["hi"])
    # --resume continues from an earlier partial run of this same model (its own picks only).
    picks: list[dict] = (
        json.loads(out_p.read_text(encoding="utf-8"))
        if "--resume" in sys.argv and out_p.exists()
        else []
    )
    max_attempts = (
        int(sys.argv[sys.argv.index("--max-attempts") + 1]) if "--max-attempts" in sys.argv else 20
    )
    attempts = 0
    while len(picks) < target and attempts < max_attempts:
        attempts += 1
        thermal_pause()
        mine = ", ".join(f"{p['en']}/{p['hi']}" for p in picks) or "(none yet)"
        prompt = (
            brief.read_text(encoding="utf-8")
            + "\n\n## Allowed Hinglish vocabulary (word<TAB>english_anchor)\n"
            + tsv.read_text(encoding="utf-8")
            + "\n\n## Existing schedule (do not reuse)\n"
            + json.dumps(existing)
            + f"\n\n## Your own earlier picks (do not repeat)\n{mine}\n\n"
            + f"Return JSON: {{\"pairs\": [{{\"en\": ..., \"hi\": ..., \"loanword\": bool}}, ...]}} "
            + f"with exactly {batch} NEW pairs following every rule."
        )
        t0 = time.time()
        try:
            # Seed varies per batch: a fixed seed on a near-identical prompt kept returning
            # already-picked pairs (0 kept in several batches of the first run).
            items = json.loads(
                generate(prompt, temperature=0.7, seed=42 + attempts + len(picks))
            ).get("pairs", [])
        except (json.JSONDecodeError, AttributeError) as e:
            print(f"batch {attempts}: unparseable ({e})", flush=True)
            continue
        kept = 0
        for it in items:
            en = str(it.get("en", "")).strip().lower()
            hi = str(it.get("hi", "")).strip().lower()
            loan = en == hi
            if not (WORD_RE.match(en) and WORD_RE.match(hi)):
                continue
            if en in used_en or hi in used_hi:
                continue
            if any(p["en"] == en or p["hi"] == hi for p in picks):
                continue
            if not loan and hi not in hi_words:
                continue
            picks.append({"en": en, "hi": hi, "loanword": loan})
            kept += 1
            if len(picks) >= target:
                break
        print(f"batch {attempts}: {len(items)} returned, {kept} kept, total {len(picks)}, "
              f"{time.time() - t0:.0f}s", flush=True)
        # checkpoint every batch so an interrupted run loses nothing (--resume picks it up)
        out_p.write_text(json.dumps(picks, indent=1, ensure_ascii=False), encoding="utf-8")
        time.sleep(5)  # throttle between GPU bursts
    out_p.write_text(json.dumps(picks, indent=1, ensure_ascii=False), encoding="utf-8")
    print(f"wrote {len(picks)} -> {out_p}")


if __name__ == "__main__":
    main()
