from __future__ import annotations

"""
How many everyday Hinglish words and spelling variants does a hi-en payload accept?

    python evals/hinglish_coverage/measure.py PAYLOAD.json.gz [--json OUT]

Looks words up the way the app does (PayloadCodec.lookupWord in app/lib/core/payload_codec.dart):
exact word, exact alternative, folded word, folded alternative, loose fold.

A word counts when any listed spelling is accepted. A variant counts when it is accepted AND gives
the same rank as the standard spelling. Acceptance does not mean the rank is sensible: words that
only match an English word of the same spelling ("door" for "far") are counted separately.
"""

import argparse
import gzip
import json
import sys
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parents[1]))

from normalize import LOOSE_PREFIX, loose_fold, normalize  # noqa: E402
from payload import _word_hash  # noqa: E402
from vocab import load_hindi_frequency, parse_hinglish_file  # noqa: E402


def lookup(word: str, payload: dict) -> list[int] | None:
    """Return [rank, qsim] for `word`, or None when the game would reject it."""
    lower = word.strip().lower()
    alt = payload.get("alt", {})
    for form in dict.fromkeys((lower, normalize(lower))):
        h = _word_hash(form, payload["salt"])
        hit = payload["words"].get(h) or alt.get(h)
        if hit is not None:
            return hit
    return alt.get(_word_hash(LOOSE_PREFIX + loose_fold(lower), payload["salt"]))


def read_list(name: str) -> dict[str, list[list[str]]]:
    """Read a TSV into {section: rows}; sections start at '# SECTION <name>'."""
    sections: dict[str, list[list[str]]] = {}
    current = ""
    for line in (HERE / name).read_text(encoding="utf-8").splitlines():
        if line.startswith("# SECTION "):
            current = line.split()[2]
        elif line.strip() and not line.startswith("#"):
            sections.setdefault(current, []).append(line.split("\t"))
    return sections


def measure(
    payload: dict, words: str = "everyday_words.tsv", variants: str = "spelling_variants.tsv"
) -> dict:
    """Score one payload against both lists."""
    hindi_words = [w for w, _ in parse_hinglish_file()] + list(load_hindi_frequency())
    hinglish = {form for w in hindi_words for form in (w, normalize(w))}
    result: dict = {"date": payload["date"], "words": {}, "variants": {}}
    for section, rows in read_list(words).items():
        hits = {r[0]: [s for s in r[0].split("|") if lookup(s, payload)] for r in rows}
        accepted = {k: v for k, v in hits.items() if v}
        result["words"][section] = {
            "n": len(rows),
            "accepted": len(accepted),
            "accepted_only_as_english": sorted(
                k for k, v in accepted.items() if not any(normalize(s) in hinglish for s in v)
            ),
            "missing": [k for k, v in hits.items() if not v],
        }
    for section, rows in read_list(variants).items():
        same, accepted_variants, failures = 0, 0, []
        for standard, variant, kind in rows:
            a, b = lookup(standard, payload), lookup(variant, payload)
            accepted_variants += b is not None
            if a is not None and b is not None and a[0] == b[0]:
                same += 1
            else:
                failures.append([standard, variant, kind, a and a[0], b and b[0]])
        result["variants"][section] = {
            "n": len(rows),
            "accepted": accepted_variants,
            "same_rank_as_standard": same,
            "failures": failures,
        }
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("payload", type=Path)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--heldout", action="store_true", help="score the held-out lists, totals only")
    args = parser.parse_args()
    if args.heldout and args.json:
        parser.error("--json lists individual misses, which must stay unseen for held-out lists")
    lists = ("heldout_words.tsv", "heldout_variants.tsv") if args.heldout else ()
    result = measure(json.loads(gzip.decompress(args.payload.read_bytes())), *lists)
    for section, r in result["words"].items():
        only_en = len(r["accepted_only_as_english"])
        print(f"words {section}: {r['accepted']}/{r['n']} accepted, {only_en} only as English")
    for section, r in result["variants"].items():
        print(
            f"variants {section}: {r['accepted']}/{r['n']} accepted, "
            f"{r['same_rank_as_standard']}/{r['n']} same rank as standard"
        )
    if args.json:
        text = json.dumps(result, indent=1, ensure_ascii=False) + "\n"
        args.json.write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
