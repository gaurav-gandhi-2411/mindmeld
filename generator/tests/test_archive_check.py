from __future__ import annotations

"""Played days that fail the current word checks are flagged, and only those."""

import gzip
import json
from datetime import date
from pathlib import Path

import pytest

from archive_check import blocked_words, check, reasons
from build_hindi_vocab import load_blocked_devanagari
from payload import _word_hash
from profanity import load_hint_blocklist
from romanize import romanize
from vocab import parse_hinglish_file

_SALT = "0123456789abcdef"


def _payload(vocab: list[str], hints: list[str], accepts: list[str] | None = None) -> dict:
    words = {_word_hash(w, _SALT): [i, 1] for i, w in enumerate(vocab, 1)}
    accepts = [_word_hash(w, _SALT) for w in accepts or []]
    words |= {h: [1, 1] for h in accepts}
    listed = [[vocab.index(w) + 1, w] for w in hints]
    return {"salt": _SALT, "n": len(vocab), "words": words, "hints": listed, "accepts": accepts}


def _why(payload: dict, lang: str = "en") -> list[str]:
    return reasons(payload, blocked_words(lang), load_hint_blocklist())


def test_a_clean_day_passes() -> None:
    assert _why(_payload(["mango", "fruit", "tree"], ["fruit"], accepts=["mangoes"])) == []


def test_a_blocked_word_counts_only_near_the_answer() -> None:
    filler = [f"w{i}" for i in range(60)]
    assert _why(_payload(["mango", "cocaine", *filler], [])) == ["cocaine at rank 2"]
    assert _why(_payload(["mango", *filler, "cocaine"], [])) == []


def test_guess_only_words_may_be_near_but_not_hints() -> None:
    assert _why(_payload(["mango", "queer", "tree"], ["tree"])) == []
    assert _why(_payload(["mango", "queer", "tree"], ["queer"])) == ["guess-only hint queer"]


def test_a_blocked_hint_fails_at_any_rank() -> None:
    vocab = ["mango", *[f"w{i}" for i in range(60)], "cocaine"]
    assert _why(_payload(vocab, ["cocaine"])) == ["blocked hint cocaine"]


def test_hinglish_spellings_of_devanagari_blocked_words_are_blocked() -> None:
    exact, _ = load_blocked_devanagari()
    curated = {word for word, _ in parse_hinglish_file()}
    spelled = {romanize(d) for d in exact} - curated - {""}
    assert len(spelled) > 100
    assert spelled <= blocked_words("hi-en")


def test_broken_ranks_fail() -> None:
    payload = _payload(["mango", "fruit", "tree"], [])
    payload["words"][_word_hash("tree", _SALT)] = [2, 1]
    assert _why(payload) == ["ranks are not 1..n"]


@pytest.mark.parametrize("stale", [True, False])
def test_flags_follow_the_check_and_leave_future_days_alone(tmp_path: Path, stale: bool) -> None:
    days = {"2026-12-01": ["mango", "tree"], "2026-12-02": ["mango", "cocaine"]}
    days["2026-12-09"] = ["mango", "cocaine"]
    (tmp_path / "en").mkdir()
    listed = []
    for day, vocab in days.items():
        file = f"en/{day}.json.gz"
        (tmp_path / file).write_bytes(gzip.compress(json.dumps(_payload(vocab, [])).encode()))
        listed.append({"date": day, "file": file} | ({"archive": False} if stale else {}))
    manifest = {"langs": {"en": {"days": listed}}}
    failing = check(tmp_path, date(2026, 12, 3), manifest)
    assert list(failing["en"]) == ["2026-12-02"]
    assert [d.get("archive") for d in listed] == [None, False, None]
