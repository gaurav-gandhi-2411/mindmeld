from __future__ import annotations

"""
Mark played days that do not pass the current word checks, so the app's archive can skip them.

    python archive_check.py PAYLOADS_REPO [--through YYYY-MM-DD] [--write]

Played payload files never change, but the blocklists grow. A day is kept out of the archive when:
  - a blocked word is among its 50 closest words, or is one of its hints;
  - a hint is a word that may now only be guessed (blocklist_hints.txt, identity_words.txt);
  - its ranks are not exactly 1..n (some Hinglish days before 2026-12-27).
--write sets "archive": false on those days in manifest.json, and removes the flag from the others.
"""

import argparse
import gzip
import json
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

from build_hindi_vocab import load_blocked_devanagari
from payload import _word_hash
from profanity import load_en_profanity, load_hi_profanity, load_hint_blocklist
from romanize import romanize
from vocab import parse_hinglish_file

TOP = 50


def blocked_words(lang: str) -> frozenset[str]:
    """Every blocked spelling for `lang`, including spellings of words blocked in Devanagari."""
    blocked = load_en_profanity() | load_hi_profanity()
    if lang == "en":
        return blocked
    exact, _ = load_blocked_devanagari()
    curated = {word for word, _ in parse_hinglish_file()}
    return blocked | ({s for d in exact if (s := romanize(d))} - curated)


def reasons(payload: dict, blocked: frozenset[str], guess_only: frozenset[str]) -> list[str]:
    """Why this day should not be in the archive; empty when it passes."""
    salt, accepts = payload["salt"], set(payload.get("accepts") or [])
    ranks = {h: v[0] for h, v in payload["words"].items() if h not in accepts}
    near = {h: rank for h, rank in ranks.items() if rank <= TOP}
    hashed = {_word_hash(w, salt): w for w in blocked}
    found = sorted(f"{hashed[h]} at rank {rank}" for h, rank in near.items() if h in hashed)
    hints = [word for _rank, word in payload["hints"]]
    found += [f"blocked hint {w}" for w in hints if w in blocked]
    found += [f"guess-only hint {w}" for w in hints if w in guess_only and w not in blocked]
    if sorted(ranks.values()) != list(range(1, payload["n"] + 1)):
        found.append("ranks are not 1..n")
    return found


def check(repo: Path, through: date, manifest: dict) -> dict[str, dict[str, list[str]]]:
    """Flag days in `manifest` in place. Returns {lang: {date: reasons}} for the failing ones."""
    guess_only = load_hint_blocklist()
    failing: dict[str, dict[str, list[str]]] = {}
    for lang, section in manifest["langs"].items():
        blocked = blocked_words(lang)
        failing[lang] = {}
        for day in section["days"]:
            day.pop("archive", None)
            if day["date"] > through.isoformat():
                continue
            payload = json.loads(gzip.decompress((repo / day["file"]).read_bytes()))
            if why := reasons(payload, blocked, guess_only):
                day["archive"] = False
                failing[lang][day["date"]] = why
    return failing


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("repo", type=Path)
    ap.add_argument("--through", type=date.fromisoformat)
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    # Tomorrow is included: it has begun somewhere, so its file can no longer change.
    through = args.through or datetime.now(UTC).date() + timedelta(days=1)
    path = args.repo / "manifest.json"
    manifest = json.loads(path.read_text(encoding="utf-8"))
    failing = check(args.repo, through, manifest)
    for lang, days in failing.items():
        total = sum(d["date"] <= through.isoformat() for d in manifest["langs"][lang]["days"])
        print(f"[{lang}] {len(days)} of {total} days up to {through} stay out of the archive")
        for day, why in days.items():
            print(f"  {day}: {'; '.join(why)}")
    if args.write:
        text = json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
        path.write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
