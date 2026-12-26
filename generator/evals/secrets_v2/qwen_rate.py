from __future__ import annotations

"""Local-model family: rate every item on the rubric with qwen2.5:7b (temperature 0, seed 42),
one item per call, blind to the other family's ratings and to each item's origin.

usage: python qwen_rate.py <RUBRIC.md> <items.json> <out.json>
Checkpoints after every item; re-running skips ids already rated.
"""

import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from ollama_common import generate, thermal_pause  # noqa: E402

CRITERIA = ("valid_word", "fair_difficulty", "unambiguous", "inoffensive")


def main() -> None:
    rubric, items_p, out_p = (Path(a) for a in sys.argv[1:4])
    items = json.loads(items_p.read_text(encoding="utf-8"))
    out: dict = json.loads(out_p.read_text(encoding="utf-8")) if out_p.exists() else {}
    rub = rubric.read_text(encoding="utf-8")
    for n, it in enumerate(items, 1):
        if it["id"] in out:
            continue
        if n % 10 == 0:
            thermal_pause()
        prompt = (
            rub
            + f"\n\nPair: {it['en']} / {it['hi']}\n\n"
            + 'Return JSON only: {"valid_word": bool, "fair_difficulty": bool, '
            + '"unambiguous": bool, "inoffensive": bool, "reason": "<= 15 words"}'
        )
        rec = None
        for _ in range(3):  # malformed JSON -> retry; still bad -> recorded as unparsed
            try:
                r = json.loads(generate(prompt, temperature=0.0, num_ctx=2048))
                if all(isinstance(r.get(c), bool) for c in CRITERIA):
                    rec = {c: r[c] for c in CRITERIA} | {"reason": str(r.get("reason", ""))[:200]}
                    break
            except json.JSONDecodeError:
                pass
        if rec is None:
            rec = {"unparsed": True}
        else:
            rec["accept"] = all(rec[c] for c in CRITERIA)
        out[it["id"]] = rec
        out_p.write_text(json.dumps(out, indent=1, ensure_ascii=False), encoding="utf-8")
        if n % 25 == 0:
            print(f"{n}/{len(items)} rated", flush=True)
        time.sleep(0.5)  # throttle
    print(f"done: {len(out)} ratings -> {out_p}")


if __name__ == "__main__":
    main()
