from __future__ import annotations

"""
Choose and order the 180 pairs of set 3 from the ratings. Deterministic.

    python evals/secrets_v3/select_pairs.py     (writes selected.json and stats.json)
"""

import hashlib
import json
from collections import Counter
from pathlib import Path

H = Path(__file__).resolve().parents[3] / "reports/warmer-secrets-v3/data"
L = lambda n: json.loads((H / n).read_text(encoding="utf-8"))  # noqa: E731
items, key, claude, gemma, diff = (
    L("items.json"),
    L("key.json"),
    L("ratings_claude.json"),
    L("ratings_gemma.json"),
    L("difficulty.json"),
)
N, LOAN_CAP, ANIMAL_CAP = 180, 24, 26
# Claude's own exclusions, by English word.
REPEATS_AN_IDEA = """happiness fun law hill countryside rock buddy song night sleep path smell morning birth wealth
smile monsoon sweets luck procession sun toothpaste pen magician poet earth lie""".split()
REMOVED_BEFORE = "mosque border freedom bag".split()
SAME_WORD = ["salty"]  # salt was the answer 308 days earlier
WEAK_OR_TOUCHY = (
    "wool servant cotton yesterday heap cement surprise shine century alley race".split()
)
ANIMALS = set(
    """monkey rabbit sparrow bee crow cow deer snake duck elephant turtle parrot tiger buffalo crocodile sheep
mosquito pigeon bear ant fox dog camel lion peacock frog spider owl goat cat horse""".split()
)
FOOD = set(
    """cake peach guava cabbage salty wheat ghee cucumber honey orange corn tomato almond butter pineapple
cauliflower cream breakfast fennel papaya pizza khichdi chocolate plum raisin sour bitter""".split()
)
BODY = set("wrist leg tongue fever bone beard cough cheek wound skin sweat elbow strength".split())
PEOPLE = set(
    """enemy barber guest king gardener writer potter queen judge neighbor bride actor farmer student thief twins
singer cook postman tailor groom""".split()
)
theme = lambda w: next(
    (
        n
        for n, s in (("animal", ANIMALS), ("food", FOOD), ("body", BODY), ("people", PEOPLE))
        if w in s
    ),
    None,
)  # noqa: E731
ex = [i["id"] for i in items if key[i["id"]] == "existing"]
rng = {
    (s, f): (min(diff[i][s][f] for i in ex), max(diff[i][s][f] for i in ex))
    for s in ("en", "hi")
    for f in ("s10", "s1000")
}
why, ok = Counter(), []
for it in items:
    i = it["id"]
    if key[i] == "existing":
        continue
    r = (
        "blind Claude judge"
        if not claude[i]["accept"]
        else "gemma2 veto"
        if i in gemma and not gemma[i].get("accept")
        else "difficulty"
        if any(not rng[s, f][0] <= diff[i][s][f] <= rng[s, f][1] for s, f in rng)
        else "repeats an idea"
        if it["en"] in REPEATS_AN_IDEA
        else "removed before"
        if it["en"] in REMOVED_BEFORE
        else "a form of a recent answer"
        if it["en"] in SAME_WORD
        else "weak or touchy"
        if it["en"] in WEAK_OR_TOUCHY
        else None
    )
    if r:
        why[r] += 1
    else:
        ok.append(it)
ok.sort(
    key=lambda x: hashlib.sha256(f"42:{x['en']}".encode()).hexdigest()
)  # one veto must not reorder the rest
chosen, loans, animals = [], 0, 0
for it in ok:
    loan, animal = it["en"] == it["hi"], it["en"] in ANIMALS
    if len(chosen) == N or (loan and loans == LOAN_CAP) or (animal and animals == ANIMAL_CAP):
        why["cap or not needed"] += 1
        continue
    chosen.append(it)
    loans, animals = loans + loan, animals + animal
order, rest = [], chosen[:]
while rest:  # no theme twice within three days, when avoidable
    recent = {theme(x["en"]) for x in order[-2:]} - {None}
    left = Counter(theme(x["en"]) for x in rest)
    pick = next(
        (
            x
            for x in rest
            if theme(x["en"]) not in recent and (theme(x["en"]) or left[None] > len(rest) // 3)
        ),
        None,
    )
    pick = pick or next((x for x in rest if theme(x["en"]) not in recent), rest[0])
    rest.remove(pick)
    order.append(pick)
near = sum(
    theme(a["en"]) is not None
    and theme(a["en"]) in {theme(b["en"]) for b in order[max(0, n - 2) : n]}
    for n, a in enumerate(order)
)
stats = {
    "items": len(items),
    "candidates": len(items) - len(ex),
    "not_chosen": dict(why),
    "selected": len(order),
    "loanwords": loans,
    "themes": {str(k): v for k, v in Counter(theme(x["en"]) for x in order).items()},
    "theme_repeats_within_3_days": near,
    "gemma_rated": len(gemma),
    "control_accepted": {
        "claude": sum(claude[i]["accept"] for i in ex),
        "gemma2": sum(bool(gemma.get(i, {}).get("accept")) for i in ex),
    },
    "difficulty_range": {f"{s}.{f}": v for (s, f), v in rng.items()},
}
(H / "selected.json").write_text(
    json.dumps([{"en": x["en"], "hi": x["hi"]} for x in order], ensure_ascii=False, indent=0),
    encoding="utf-8",
)
(H / "stats.json").write_text(json.dumps(stats, indent=1), encoding="utf-8")
print(json.dumps(stats))
print(" ".join(f"{x['en']}/{x['hi']}" for x in order))
print("reserve:", " ".join(f"{x['en']}/{x['hi']}" for x in ok if x not in chosen))
