from __future__ import annotations

"""The Hinglish coverage lists, and a lookup that must match the app (PayloadCodec.lookupWord)."""

from evals.hinglish_coverage.measure import lookup, read_list
from payload import _word_hash

SALT = "0123456789abcdef"


def _payload(words: dict[str, list[int]], alt: dict[str, list[int]]) -> dict:
    return {
        "salt": SALT,
        "words": {_word_hash(w, SALT): v for w, v in words.items()},
        "alt": {_word_hash(w, SALT): v for w, v in alt.items()},
    }


def test_lists_keep_the_audit_rows_and_the_required_sizes() -> None:
    words = read_list("everyday_words.tsv")
    variants = read_list("spelling_variants.tsv")
    assert (len(words["audit-121"]), len(variants["audit-30"])) == (121, 30)
    assert sum(map(len, words.values())) >= 300
    assert sum(map(len, variants.values())) >= 100
    assert all(len(r) == 2 for rows in words.values() for r in rows)
    assert all(len(r) == 3 for rows in variants.values() for r in rows)


def test_no_row_is_counted_twice() -> None:
    spellings = [
        s
        for rows in read_list("everyday_words.tsv").values()
        for r in rows
        for s in r[0].split("|")
    ]
    pairs = [tuple(r[:2]) for rows in read_list("spelling_variants.tsv").values() for r in rows]
    assert len(spellings) == len(set(spellings))
    assert len(pairs) == len(set(pairs))


def test_lookup_order_matches_the_app() -> None:
    p = _payload(
        {"barish": [5, 0], "gaana": [2, 0]}, {"gaana": [9, 0], "gana": [2, 0], "kitab": [7, 0]}
    )
    assert lookup(" Gaana ", p) == [2, 0]  # exact word beats an alternative
    assert lookup("gana", p) == [2, 0]  # exact alternative
    assert lookup("baarish", p) == [5, 0]  # folded word
    assert lookup("kitaab", p) == [7, 0]  # folded alternative
    assert lookup("suraj", p) is None
