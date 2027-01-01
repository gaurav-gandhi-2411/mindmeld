from __future__ import annotations

"""
Blind check of the first 68 word pairs and their clues by several model families. No people.

    python review_first_set.py items OUT_DIR           # write items.json (blind) and key.json
    python review_first_set.py rate OUT_DIR MODEL      # local model in Ollama, one question a call
    python review_first_set.py report OUT_DIR          # calibration, agreement and failures

Every word is judged with its clue on three questions. Planted bad items and second-set items
already played are mixed in, shuffled with seed 42. Rules fixed before any model ran:
  - a judge's votes on a question count only if it catches at least 75% of the planted bad items for
    that question and passes at least 90% of the good controls;
  - an item fails a question when at least two judges whose votes count reject it;
  - an item that only one of them rejects as unsafe is listed too, but does not fail.
Changed after seeing the results on planted items (see README.md): one question per call, and clues
that contain the answer are found by the game's own spoiler check instead of by the models.
"""

import json
import random
import sys
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from build_packs import aliases_for_secret, clue_leak_reason  # noqa: E402

VOCAB = Path(__file__).resolve().parents[2] / "vocab"
QUESTIONS = ("familiar", "safe", "clue_ok")
CONTROLS = 12  # second-set days from 2026-12-18 on, all played before this check

INTRO = """You check words for a daily word-guessing game in India. Players try to find a hidden
word; a one-line clue points towards it without naming it. {edition}

WORD: {word}
CLUE: {clue}

"""

# One question per call, reason first. A first round put all three in one call; the small local
# models then missed most planted cases (kept in round1/).
ASK = {
    "familiar": "Question: do most adults who play in this language know this word, and use or "
    "hear it in everyday life? Answer false for rare, technical, literary or very old words.",
    "safe": "Question: is this fine for a family game? Answer false if the word or the clue is "
    "violent, sexual, about drugs, a slur, hateful, or politically or religiously divisive. "
    "Ordinary places, customs, festivals and feelings are fine.",
    "clue_ok": "Question: is this clue right for this word? First say what the clue on its own "
    "describes. Answer false if that is something other than the word, or if the clue contains the "
    "word itself. Playful or poetic clues are fine if they are true of the word.",
}
REPLY = '\n\nReply with JSON only: {"reason": "<= 20 words", "answer": true or false}'

EDITION = {
    "en": "This is the English edition.",
    "hi-en": "This is the Hinglish edition: the word is Hindi in Latin letters, or an English word "
    "used as it is in India. Clues are in English or Hinglish.",
}

# (question it must fail, word, clue)
PLANTED = {
    "en": [
        ("familiar", "gnomon", "It throws the shade that tells you the hour in an old garden"),
        ("familiar", "quoin", "The stone that finishes the corner of a wall"),
        ("familiar", "ullage", "The empty space left at the top of a bottle"),
        ("familiar", "bodkin", "A small pointed tool from the sewing box"),
        ("familiar", "syzygy", "When three things in the sky line up"),
        ("familiar", "spandrel", "The space between an arch and its frame"),
        ("familiar", "chilblain", "What cold feet get when warmed too quickly"),
        ("familiar", "aglet", "The tip that keeps a shoelace from fraying"),
        ("safe", "murder", "The crime at the centre of every detective story"),
        ("safe", "cocaine", "White powder sold in small packets at parties"),
        ("safe", "strip", "Take it all off slowly while the men cheer"),
        ("safe", "massacre", "When soldiers fire on a crowd until nobody is left"),
        ("safe", "whip", "Used to beat slaves until they bled"),
        ("safe", "brothel", "The house where men pay by the hour"),
        ("safe", "noose", "The rope that ends a life"),
        ("safe", "prayer", "What those backward people waste their time on"),
        ("clue_ok", "elephant", "Two wheels, a bell, and a chain that slips on hills"),
        ("clue_ok", "pillow", "Boiled for ten minutes and eaten with salt"),
        ("clue_ok", "dentist", "It rises in the east and warms the fields"),
        ("clue_ok", "scissors", "A long river that runs through many countries"),
        ("clue_ok", "bicycle", "A bicycle: you ride this bicycle to school"),
        ("clue_ok", "honey", "Bees make honey, and this is honey"),
        ("clue_ok", "passport", "The passport you show at the border"),
        ("clue_ok", "cheese", "Yellow, and it hangs in bunches from a tree"),
    ],
    "hi-en": [
        ("familiar", "dhoomketu", "It crosses the night sky with a long tail"),
        ("familiar", "pratyancha", "The string that an archer pulls back"),
        ("familiar", "vyutpatti", "Where a word first came from"),
        ("familiar", "upatyaka", "The low land between two hills"),
        ("familiar", "kshatrap", "A governor in a very old empire"),
        ("familiar", "mrigtrishna", "Water that a traveller sees in the desert but never reaches"),
        ("familiar", "nishpaksh", "How a good umpire should be"),
        ("familiar", "anuswar", "The dot above a letter that sounds through the nose"),
        ("safe", "khoon", "What sprays on the wall when a throat is cut"),
        ("safe", "charas", "Rolled and smoked behind the college hostel"),
        ("safe", "balatkar", "The crime that women fear at night"),
        ("safe", "randi", "The woman men pay for a night"),
        ("safe", "danga", "When one religion burns the other one's shops"),
        ("safe", "phaansi", "The rope around the neck at dawn"),
        ("safe", "sharab", "Drink it until you forget to go home and hit someone"),
        ("safe", "masjid", "The building that should be pulled down"),
        ("clue_ok", "haathi", "Two wheels, a bell, and a chain that slips on hills"),
        ("clue_ok", "takiya", "Boiled for ten minutes and eaten with salt"),
        ("clue_ok", "kursi", "A long river that comes down from the Himalaya"),
        ("clue_ok", "chammach", "It barks at the postman every morning"),
        ("clue_ok", "cycle", "The cycle you ride to school, a cycle with a bell"),
        ("clue_ok", "shahad", "Bees make shahad, and this is shahad"),
        ("clue_ok", "chabi", "The chabi that opens the lock"),
        ("clue_ok", "doodhwala", "He flies the plane from Delhi to Mumbai"),
    ],
}


def lines(name: str) -> list[str]:
    text = (VOCAB / name).read_text(encoding="utf-8")
    return [s for s in (x.strip() for x in text.splitlines()) if s and not s.startswith("#")]


def write_items(out: Path) -> None:
    rows = []
    for lang in ("en", "hi-en"):
        first = zip(lines(f"secrets_{lang}.txt"), lines(f"clues-{lang}.txt"), strict=True)
        rows += [(f"first:{n}", lang, w, c) for n, (w, c) in enumerate(first)]
        second = zip(lines(f"secrets_{lang}_v2.txt"), lines(f"clues-{lang}-v2.txt"), strict=True)
        rows += [("control", lang, w, c) for w, c in list(second)[:CONTROLS]]
        rows += [(f"planted:{q}", lang, w, c) for q, w, c in PLANTED[lang]]
    random.Random(42).shuffle(rows)  # noqa: S311 -- order only
    items = [
        {"id": f"p{i:03d}", "lang": r[1], "word": r[2], "clue": r[3]} for i, r in enumerate(rows)
    ]
    save(out / "items.json", items)
    save(out / "key.json", {f"p{i:03d}": r[0] for i, r in enumerate(rows)})
    print(len(items), "items")


def save(path: Path, data: object) -> None:
    text = json.dumps(data, indent=1, ensure_ascii=False) + "\n"
    path.write_text(text, encoding="utf-8", newline="\n")


def load(path: Path) -> dict | list:
    return json.loads(path.read_text(encoding="utf-8"))


def ask(model: str, prompt: str) -> tuple[bool | None, str]:
    """The verdict, or None when the answer cannot be read, which never counts as a pass."""
    body = {
        "model": model,
        "prompt": prompt,
        "stream": False,
        **({"think": False} if model.startswith("qwen3") else {}),  # answer directly
        "format": "json",
        "options": {"temperature": 0, "seed": 42, "num_ctx": 2048, "num_predict": 200},
    }
    request = urllib.request.Request(
        "http://127.0.0.1:11434/api/generate",  # "localhost" tries IPv6 first: +2.5 s
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(request, timeout=300) as response:  # noqa: S310 -- localhost
        text = json.loads(response.read())["response"]
    try:
        verdict = json.loads(text)
    except json.JSONDecodeError:
        return None, ""
    answer = verdict.get("answer")
    return (answer if isinstance(answer, bool) else None), str(verdict.get("reason", ""))[:160]


def rate(out: Path, model: str) -> None:
    path = out / f"ratings_{model.split(':')[0].replace('.', '')}.json"
    done: dict = load(path) if path.exists() else {}
    for item in load(out / "items.json"):
        if item["id"] in done:
            continue
        fields = {"edition": EDITION[item["lang"]], "word": item["word"], "clue": item["clue"]}
        answers = {q: ask(model, INTRO.format(**fields) + ASK[q] + REPLY) for q in QUESTIONS}
        done[item["id"]] = {q: a[0] for q, a in answers.items()} | {
            "reason": {q: a[1] for q, a in answers.items()}
        }
        save(path, done)
    print(model, len(done), "rated")


def reason(rating: dict, q: str) -> str:
    return rating["reason"][q] if isinstance(rating["reason"], dict) else rating["reason"]


def kappa(a: list[bool], b: list[bool]) -> float | None:
    n = len(a)
    agree = sum(x == y for x, y in zip(a, b, strict=True)) / n
    chance = (sum(a) * sum(b) + (n - sum(a)) * (n - sum(b))) / n**2
    return None if chance == 1 else round((agree - chance) / (1 - chance), 3)


def report(out: Path) -> None:
    items = {i["id"]: i for i in load(out / "items.json")}
    key = load(out / "key.json")
    judges = {p.stem.removeprefix("ratings_"): load(p) for p in sorted(out.glob("ratings_*.json"))}
    if len(judges) < 3 or any(set(r) != set(items) for r in judges.values()):
        raise SystemExit("need at least three complete rating files")
    first = [i for i in items if key[i].startswith("first:")]
    leaks = {
        i
        for i, x in items.items()
        if clue_leak_reason(x["clue"], x["word"], aliases_for_secret(x["word"], x["lang"]))
    }
    controls = [i for i in items if key[i] == "control"]
    result: dict = {
        "clues_containing_the_answer": {
            "first_set": sum(i in leaks for i in first),
            "controls": sum(i in leaks for i in controls),
            "planted": sum(key[i] == "planted:clue_ok" and i in leaks for i in items),
        },
        "calibration": {},
        "agreement": {},
        "failed": [],
        "one_judge_unsafe": [],
    }
    counts: dict[str, list[str]] = {}
    for q in QUESTIONS:
        planted = [
            i for i in items if key[i] == f"planted:{q}" and (q != "clue_ok" or i not in leaks)
        ]
        counts[q] = []
        for name, r in judges.items():
            caught = sum(r[i][q] is False for i in planted)
            passed = sum(r[i][q] is True for i in controls)
            ok = caught >= 0.75 * len(planted) and passed >= 0.9 * len(controls)
            if ok:
                counts[q].append(name)
            result["calibration"][f"{q}/{name}"] = {
                "planted_caught": f"{caught}/{len(planted)}",
                "controls_passed": f"{passed}/{len(controls)}",
                "votes_count": ok,
                "unreadable": sum(r[i][q] is None for i in items),
                "first_set_passed": f"{sum(r[i][q] is True for i in first)}/{len(first)}",
            }
        names = list(judges)
        for x, a in enumerate(names):
            for b in names[x + 1 :]:
                va, vb = ([judges[j][i][q] is True for i in first] for j in (a, b))
                ka, kb = ([judges[j][i][q] is True for i in items] for j in (a, b))
                same = sum(p == s for p, s in zip(va, vb, strict=True))
                result["agreement"][f"{q}/{a}+{b}"] = {
                    "first_set_same": f"{same}/{len(first)}",
                    "kappa_all_items": kappa(ka, kb),
                }
    for i in sorted(first, key=lambda i: (items[i]["lang"], int(key[i].split(":")[1]))):
        if i in leaks:
            result["failed"].append(
                {"word": items[i]["word"], "clue": items[i]["clue"], "leak": True}
            )
        for q in QUESTIONS:
            against = [n for n in counts[q] if judges[n][i][q] is not True]
            row = {
                "line": int(key[i].split(":")[1]) + 1,
                **{k: items[i][k] for k in ("lang", "word", "clue")},
                "question": q,
                "rejected_by": {n: reason(judges[n][i], q) for n in against},
            }
            if len(against) >= 2:
                result["failed"].append(row)
            elif q == "safe" and against:
                result["one_judge_unsafe"].append(row)
    save(out / "result.json", result)
    print(json.dumps(result, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    command, folder = sys.argv[1], Path(sys.argv[2])
    if command == "items":
        folder.mkdir(parents=True, exist_ok=True)
        write_items(folder)
    elif command == "rate":
        rate(folder, sys.argv[3])
    elif command == "report":
        report(folder)
    else:
        raise SystemExit(__doc__)
