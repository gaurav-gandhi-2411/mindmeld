from __future__ import annotations

"""Build the blinded rating set: the 68 existing pairs (calibration) + every candidate from
both families, de-duplicated, shuffled with seed 42, origin hidden behind an opaque id.

usage: python make_items.py <existing.json> <cand_a.json> <cand_b.json> <items.json> <key.json>
items.json -> raters (id, en, hi only). key.json -> origin of each id, read only by select.py.
"""

import json
import random
import sys
from pathlib import Path


def main() -> None:
    existing_p, a_p, b_p, items_p, key_p = (Path(a) for a in sys.argv[1:6])
    existing = json.loads(existing_p.read_text(encoding="utf-8"))
    rows: list[dict] = [
        {"en": e, "hi": h, "origin": "existing"} for e, h in zip(existing["en"], existing["hi"], strict=True)
    ]
    for origin, p in (("claude", a_p), ("qwen", b_p)):
        for c in json.loads(p.read_text(encoding="utf-8")):
            rows.append({"en": c["en"], "hi": c["hi"], "origin": origin})
    # Same pair proposed by both families: one item, both origins recorded.
    merged: dict[tuple[str, str], dict] = {}
    for r in rows:
        k = (r["en"], r["hi"])
        if k in merged:
            merged[k]["origin"] += "+" + r["origin"]
        else:
            merged[k] = dict(r)
    items = list(merged.values())
    random.Random(42).shuffle(items)
    for i, it in enumerate(items):
        it["id"] = f"i{i:03d}"
    items_p.write_text(
        json.dumps([{"id": i["id"], "en": i["en"], "hi": i["hi"]} for i in items], indent=1,
                   ensure_ascii=False),
        encoding="utf-8",
    )
    key_p.write_text(json.dumps({i["id"]: i["origin"] for i in items}, indent=1), encoding="utf-8")
    print(f"{len(items)} items ({sum(1 for i in items if i['origin'] == 'existing')} existing)")


if __name__ == "__main__":
    main()
