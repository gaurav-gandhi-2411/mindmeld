from __future__ import annotations

"""The answer's English names travel in "near", which the app answers with "say it in Hindi"."""

from datetime import date

import numpy as np
import pytest

import payload
from payload import _word_hash, build_pack_payload, build_payload
from profanity import load_en_profanity, load_hi_profanity
from schedule import load_schedule, v2_schedule_path
from vocab import (
    load_answer_forms,
    load_both_languages,
    load_english_names,
    load_hindi_frequency,
    load_lookalikes,
    parse_hinglish_file,
)

_DAY = date(2027, 1, 5)
_VOCAB = ["kitaab", "school", "book", "chai", "mandir", "khidki"]


def _matrix() -> np.ndarray:
    m = np.random.default_rng(42).standard_normal((len(_VOCAB), 8)).astype(np.float32)
    return m / np.linalg.norm(m, axis=1, keepdims=True)


def test_hinglish_day_and_pack_carry_the_names() -> None:
    day = build_payload(_VOCAB, _matrix(), "kitaab", "hi-en", _DAY)
    pack = build_pack_payload(_VOCAB, _matrix(), "kitaab", "hi-en", "x-001", "x", 1)
    for p in (day, pack):
        assert p["near"] == [_word_hash("book", p["salt"])]


def test_only_the_list_is_new_in_the_file(monkeypatch: pytest.MonkeyPatch) -> None:
    """Older app versions read every other field exactly as before."""
    p = build_payload(_VOCAB, _matrix(), "kitaab", "hi-en", _DAY)
    assert p["words"][p["near"][0]][0] > 1  # the English word keeps its ordinary rank
    del p["near"]
    monkeypatch.setattr(payload, "load_english_names", dict)
    assert p == build_payload(_VOCAB, _matrix(), "kitaab", "hi-en", _DAY)


def test_english_edition_and_loanwords_have_no_list() -> None:
    assert "near" not in build_payload(_VOCAB, _matrix(), "book", "en", _DAY)
    assert "near" not in build_payload(_VOCAB, _matrix(), "school", "hi-en", _DAY)


def test_no_name_is_a_hindi_word_a_winning_form_or_blocked() -> None:
    names = load_english_names()
    listed = {n for ns in names.values() for n in ns}
    hindi = {w for w, _ in parse_hinglish_file()} | set(load_hindi_frequency())
    hindi |= set(load_lookalikes()) | load_both_languages()
    assert not listed & hindi
    assert not listed & (load_en_profanity() | load_hi_profanity())
    forms = load_answer_forms("hi-en")
    assert not [a for a, ns in names.items() if {a, *forms.get(a, [])} & set(ns)]
    assert all(len(ns) == len(set(ns)) <= 12 for ns in names.values())


def test_most_hindi_answers_have_a_name() -> None:
    """138 of the 180 current answers; the rest are loanwords or lost every name in the checks."""
    answers = set(load_schedule("hi-en", v2_schedule_path("hi-en")))
    assert len(answers & load_english_names().keys()) >= 138
