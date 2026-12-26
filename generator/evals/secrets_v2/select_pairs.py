from __future__ import annotations

"""Combine the two families' blind ratings, calibrate, filter and select the epoch-2 pairs.

usage (from generator/, uv venv):
    python evals/secrets_v2/select_pairs.py <data_dir> [--n 180]
data_dir must hold: items.json, key.json, ratings_claude.json, ratings_qwen.json,
difficulty.json (difficulty.py over items.json). Writes selected.json + stats.json there.

Pipeline (every rejection is counted by reason in stats.json):
  1. Calibration: each judge's acceptance rate on the 68 existing (human-curated) pairs; the
     run is only valid if BOTH are >= 90% (GG decision A).
  2. Agreement: Cohen's kappa on accept/reject over every item both judges rated (shared set).
  3. Consensus: keep candidates BOTH judges accept.
  4. The game's own validators: secret in its edition's vocab (schedule.validate_schedule
     semantics), not in the profanity/slur blocklists (en; hi-en uses en + hi lists).
  5. No repeat within 365 days of history: no epoch-1 secret (every one of the 68 was used
     within the 365 days before EPOCH2_START), and no duplicate within the selection.
  6. Difficulty: s@10 and s@1000 (difficulty.py) inside the existing pairs' [min, max] for
     both editions.
  7. Selection: survivors shuffled with seed 42; loanword pairs capped at the existing ratio
     (9/68); first n kept, in that order, as the epoch-2 schedule.
"""

import json
import random
import re
import sys
from pathlib import Path

GEN = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(GEN))

from config import EPOCH2_START, START_DATE  # noqa: E402
from profanity import load_en_profanity, load_hi_profanity  # noqa: E402
from schedule import load_schedule  # noqa: E402

FEATURES = ("s10", "s1000")


def norm(word: str) -> str:
    """Romanization-variant key: collapse runs of a repeated letter, so thali == thaali.
    Only doubled letters are merged (the dominant Hinglish spelling variant); oo/u is not."""
    return re.sub(r"(.)\1+", r"\1", word)


def cohen_kappa(a: list[bool], b: list[bool]) -> float:
    n = len(a)
    po = sum(x == y for x, y in zip(a, b, strict=True)) / n
    pa, pb = sum(a) / n, sum(b) / n
    pe = pa * pb + (1 - pa) * (1 - pb)
    return 1.0 if pe == 1 else (po - pe) / (1 - pe)


def main() -> None:
    d = Path(sys.argv[1])
    n_target = int(sys.argv[sys.argv.index("--n") + 1]) if "--n" in sys.argv else 180
    load = lambda name: json.loads((d / name).read_text(encoding="utf-8"))  # noqa: E731
    items, key = load("items.json"), load("key.json")
    rc, rq = load("ratings_claude.json"), load("ratings_qwen.json")
    diff = {(x["en"], x["hi"]): x for x in load("difficulty.json")}

    def acc(r: dict, i: str) -> bool | None:
        v = r.get(i, {})
        return None if v.get("unparsed") or "accept" not in v else bool(v["accept"])

    stats: dict = {"items": len(items), "by_origin": {}}
    for i in items:
        o = key[i["id"]]
        stats["by_origin"][o] = stats["by_origin"].get(o, 0) + 1

    # 1. calibration on existing pairs
    existing = [i for i in items if key[i["id"]] == "existing"]
    calib = {}
    for name, r in (("claude", rc), ("qwen", rq)):
        vals = [acc(r, i["id"]) for i in existing]
        rated = [v for v in vals if v is not None]
        calib[name] = {"rated": len(rated), "accepted": sum(rated),
                       "rate": round(sum(rated) / len(rated), 4) if rated else None,
                       "rejected_existing": [f"{i['en']}/{i['hi']}" for i, v in
                                             zip(existing, vals, strict=True) if v is False]}
    stats["calibration"] = calib
    stats["calibration_pass"] = all((c["rate"] or 0) >= 0.90 for c in calib.values())

    # 2. kappa over the shared set (all items both judges parsed) and over existing only
    def kappa_on(subset: list[dict]) -> dict:
        pairs = [(acc(rc, i["id"]), acc(rq, i["id"])) for i in subset]
        pairs = [(a, b) for a, b in pairs if a is not None and b is not None]
        if not pairs:
            return {"n": 0, "kappa": None}
        a, b = zip(*pairs, strict=True)
        return {"n": len(pairs), "kappa": round(cohen_kappa(list(a), list(b)), 4),
                "agree": sum(x == y for x, y in pairs)}
    stats["kappa_all_items"] = kappa_on(items)
    stats["kappa_existing"] = kappa_on(existing)
    stats["unparsed"] = {"claude": sum(1 for i in items if acc(rc, i["id"]) is None),
                         "qwen": sum(1 for i in items if acc(rq, i["id"]) is None)}

    # 3-6 filters on candidates
    cands = [i for i in items if key[i["id"]] != "existing"]
    rejects: dict[str, list[str]] = {}

    def reject(reason: str, it: dict) -> None:
        rejects.setdefault(reason, []).append(f"{it['en']}/{it['hi']}")

    ex = [diff[(i["en"], i["hi"])] for i in existing]
    rng = {}
    for side in ("en_profile", "hi_profile"):
        for f in FEATURES:
            vals = [x[side][f] for x in ex if x[side]]
            rng[f"{side}.{f}"] = (min(vals), max(vals))
    stats["difficulty_range_existing"] = rng

    en_bad, hi_bad = load_en_profanity(), load_en_profanity() | load_hi_profanity()
    v1_en, v1_hi = set(load_schedule("en")), set(load_schedule("hi-en"))
    v1_en_n, v1_hi_n = {norm(w) for w in v1_en}, {norm(w) for w in v1_hi}
    # Epoch 1 ran START_DATE..EPOCH2_START-1 (189 days < 365) cycling all 68 pairs at least
    # twice, so every epoch-1 secret falls inside the 365-day look-back of every epoch-2 date.
    stats["epoch1_days_before_epoch2"] = (EPOCH2_START - START_DATE).days

    consensus, passed = 0, []
    for it in cands:
        a, b = acc(rc, it["id"]), acc(rq, it["id"])
        if a is not True or b is not True:
            reject("not_both_judges_accept", it)
            continue
        consensus += 1
        dx = diff[(it["en"], it["hi"])]
        if dx["en_profile"] is None:
            reject("en_not_in_vocab", it)
            continue
        if dx["hi_profile"] is None:
            reject("hi_not_in_vocab", it)
            continue
        if it["en"] in en_bad or it["hi"] in hi_bad:
            reject("blocklist", it)
            continue
        if (it["en"] in v1_en or it["hi"] in v1_hi or norm(it["en"]) in v1_en_n
                or norm(it["hi"]) in v1_hi_n):
            reject("repeat_within_365d", it)  # exact, or a doubled-letter spelling variant
            continue
        out = [f"{s}.{f}" for s in ("en_profile", "hi_profile") for f in FEATURES
               if not rng[f"{s}.{f}"][0] <= dx[s][f] <= rng[f"{s}.{f}"][1]]
        if out:
            reject("difficulty_out_of_range", it)
            continue
        passed.append(it)
    # duplicates within the selection (same en or same hi under different pairings)
    seen_en, seen_hi, uniq = set(), set(), []
    for it in passed:
        if norm(it["en"]) in seen_en or norm(it["hi"]) in seen_hi:
            reject("duplicate_word", it)  # exact or doubled-letter spelling variant
            continue
        seen_en.add(norm(it["en"]))
        seen_hi.add(norm(it["hi"]))
        uniq.append(it)

    random.Random(42).shuffle(uniq)
    loan_cap = round(n_target * 9 / 68)
    chosen, loans = [], 0
    for it in uniq:
        is_loan = it["en"] == it["hi"]
        if is_loan and loans >= loan_cap:
            reject("loanword_cap", it)
            continue
        if len(chosen) < n_target:
            chosen.append(it)
            loans += is_loan
    stats.update({
        "candidates": len(cands),
        "consensus_accepted": consensus,
        "consensus_rate": round(consensus / len(cands), 4),
        "validator_survivors": len(uniq),
        "rejects_by_reason": {k: len(v) for k, v in rejects.items()},
        "rejects_detail": rejects,
        "selected": len(chosen),
        "selected_loanwords": loans,
        "selected_by_origin": {},
    })
    for it in chosen:
        o = key[it["id"]]
        stats["selected_by_origin"][o] = stats["selected_by_origin"].get(o, 0) + 1

    def dist(rows: list[dict]) -> dict:
        out = {}
        for side in ("en_profile", "hi_profile"):
            for f in FEATURES:
                v = sorted(diff[(r["en"], r["hi"])][side][f] for r in rows
                           if diff[(r["en"], r["hi"])][side])
                out[f"{side}.{f}"] = {"min": v[0], "p50": v[len(v) // 2], "max": v[-1],
                                      "mean": round(sum(v) / len(v), 4)} if v else None
        return out
    stats["difficulty_existing"] = dist(existing)
    stats["difficulty_selected"] = dist(chosen)
    (d / "selected.json").write_text(
        json.dumps([{"en": c["en"], "hi": c["hi"], "origin": key[c["id"]]} for c in chosen],
                   indent=1, ensure_ascii=False), encoding="utf-8")
    (d / "stats.json").write_text(json.dumps(stats, indent=1, ensure_ascii=False), encoding="utf-8")
    print(json.dumps({k: v for k, v in stats.items() if k != "rejects_detail"}, indent=1))


if __name__ == "__main__":
    main()
