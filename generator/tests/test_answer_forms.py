from __future__ import annotations

"""Singular and plural forms of the answer win, in every app version and both languages."""

from datetime import date

import numpy as np
import pytest

from normalize import normalize
from payload import _word_hash, build_payload
from profanity import load_en_profanity, load_hi_profanity
from schedule import load_schedule, schedule_path
from vocab import load_answer_forms, load_en_vocab, load_hien_vocab

_DAY = date(2027, 1, 5)
_VOCAB = {
    "en": ["mango", "fruit", "mangoes", "table", "window", "lamp"],
    "hi-en": ["kitaab", "school", "kitaaben", "chai", "mandir", "khidki"],
}


def _payload(lang: str) -> dict:
    vocab = _VOCAB[lang]
    matrix = np.random.default_rng(42).standard_normal((len(vocab), 8)).astype(np.float32)
    matrix /= np.linalg.norm(matrix, axis=1, keepdims=True)
    return build_payload(vocab, matrix, vocab[0], lang, _DAY)


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_every_listed_form_wins(lang: str) -> None:
    p = _payload(lang)
    forms = load_answer_forms(lang)[_VOCAB[lang][0]]
    # "words" and not "alt": the app reads "alt" for hi-en only.
    hits = [p["words"].get(_word_hash(f, p["salt"])) for f in forms]
    assert forms and all(h is not None and h[0] == 1 for h in hits)
    assert {_word_hash(f, p["salt"]) for f in forms} <= set(p["accepts"])


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_forms_leave_the_other_ranks_a_permutation(lang: str) -> None:
    p = _payload(lang)
    ranked = [v[0] for h, v in p["words"].items() if h not in p["accepts"]]
    assert p["n"] == len(_VOCAB[lang]) - 1  # the plural is no longer a word of its own
    assert sorted(ranked) == list(range(1, p["n"] + 1))
    assert all(p["words"][h][0] == 1 for h in p["accepts"])


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_forms_files_are_consistent(lang: str) -> None:
    forms = load_answer_forms(lang)
    answers = {a for epoch in (2, 3) for a in load_schedule(lang, schedule_path(lang, epoch))}
    vocab = set(load_en_vocab() if lang == "en" else load_hien_vocab())
    blocked = load_en_profanity() | load_hi_profanity()
    assert set(forms) <= answers <= vocab
    listed = [f for fs in forms.values() for f in fs]
    assert not {g for f in listed for g in (f, normalize(f))} & blocked
    assert not [a for a, fs in forms.items() if a in fs]
