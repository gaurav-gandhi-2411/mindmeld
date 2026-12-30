"""Add a newly built puzzle set to a mindmeld-payloads checkout.

Used by the "Generate puzzle set" workflow in mindmeld-payloads, after two independent builds.
Only adds: it stops if a day already exists, so it can never change a published puzzle.

    python add_set.py PAYLOADS_DIR BUILD_A BUILD_B DAYS

Each build holds {lang}/YYYY-MM-DD.json.gz, as build.py writes them.
"""

from __future__ import annotations

import gzip
import json
import re
import sys
from datetime import date, timedelta
from pathlib import Path

from archive_check import blocked_words, reasons
from config import START_DATE
from manifest import build_manifest, merge_manifests, write_manifest
from payload import decode_secret
from profanity import load_hint_blocklist
from schedule import secret_for_date

LANGS = ("en", "hi-en")
NO_REPEAT_DAYS = 365


def _last_use(day: date, lang: str) -> date | None:
    """The latest day within a year before `day` with the same answer."""
    answer = secret_for_date(day, lang)
    earlier = (day - timedelta(days=i) for i in range(1, NO_REPEAT_DAYS + 1))
    return next(
        (d for d in earlier if d >= START_DATE and secret_for_date(d, lang) == answer), None
    )


def problems(payloads: Path, build_a: Path, build_b: Path, count: int) -> list[str]:
    """Everything that should stop the new days from being added; empty when they are fine."""
    published = json.loads((payloads / "manifest.json").read_text(encoding="utf-8"))
    guess_only = load_hint_blocklist()
    found: list[str] = []
    dates: dict[str, list[date]] = {}
    for lang in LANGS:
        names = sorted(f.name for f in (build_a / lang).glob("*.json.gz"))
        if not names or names != sorted(f.name for f in (build_b / lang).glob("*.json.gz")):
            found.append(f"{lang}: the two builds do not hold the same days")
            continue
        days = dates[lang] = [date.fromisoformat(n[:10]) for n in names]
        if len(days) != count:
            found.append(f"{lang}: {len(days)} days, expected {count}")
        last = date.fromisoformat(max(d["date"] for d in published["langs"][lang]["days"]))
        if days != [last + timedelta(days=i + 1) for i in range(len(days))]:
            found.append(f"{lang}: days must follow {last} without a gap")
        blocked = blocked_words(lang)
        for name, day in zip(names, days, strict=True):
            raw = (build_a / lang / name).read_bytes()
            if raw != (build_b / lang / name).read_bytes():
                found.append(f"{lang}/{name}: the two builds differ")
            if (payloads / lang / name).exists():
                found.append(f"{lang}/{name}: already published")
            payload = json.loads(gzip.decompress(raw))
            if (payload["date"], payload["lang"]) != (day.isoformat(), lang):
                found.append(f"{lang}/{name}: holds another day or language")
            if decode_secret(payload) != secret_for_date(day, lang):
                found.append(f"{lang}/{name}: not the scheduled answer")
            # The schedule starts a set over when its words run out, or when the next set is missing.
            if (again := _last_use(day, lang)) is not None:
                found.append(f"{lang}/{name}: repeats the answer of {again}")
            clue = payload["clue"].lower()
            if not clue.strip():
                found.append(f"{lang}/{name}: empty clue")
            if any(re.search(rf"\b{re.escape(b)}\b", clue) for b in blocked if b in clue):
                found.append(f"{lang}/{name}: blocked word or phrase in the clue")
            found += [f"{lang}/{name}: {r}" for r in reasons(payload, blocked, guess_only)]
    if len({tuple(d) for d in dates.values()}) > 1:
        found.append("the languages do not cover the same days")
    return found


def add(payloads: Path, build: Path) -> int:
    """Copy the new days in and list them in manifest.json. Returns the number of files."""
    lang_days: dict[str, list[dict]] = {}
    for lang in LANGS:
        lang_days[lang] = []
        for source in sorted((build / lang).glob("*.json.gz")):
            raw = source.read_bytes()
            (payloads / lang / source.name).write_bytes(raw)
            lang_days[lang].append(
                {"date": source.name[:10], "file": f"{lang}/{source.name}", "bytes": len(raw)}
            )
    published = json.loads((payloads / "manifest.json").read_text(encoding="utf-8"))
    write_manifest(merge_manifests(published, build_manifest(lang_days)), payloads)
    return sum(len(days) for days in lang_days.values())


def main() -> int:
    payloads, build_a, build_b = (Path(a) for a in sys.argv[1:4])
    if found := problems(payloads, build_a, build_b, int(sys.argv[4])):
        print(*found[:50], f"{len(found)} problem(s); nothing was added", sep="\n")
        return 1
    print(f"added {add(payloads, build_a)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
