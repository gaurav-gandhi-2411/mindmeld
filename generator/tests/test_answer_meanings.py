from __future__ import annotations

"""Hinglish days are ranked against the English meaning of the answer."""

from datetime import date

import numpy as np

from payload import _word_hash, build_payload, dequantize
from schedule import load_schedule, v2_schedule_path
from vocab import load_answer_meanings

_DAY = date(2027, 1, 1)
_VOCAB = ["chawal", "chashma", "rice", "bread", "cloud"]
# "chashma" is spelled like the answer and sits next to it; "rice" is what the answer means.
_MATRIX = np.array(
    [[1, 0, 0], [0.99, 0.141, 0], [0, 1, 0], [0, 0.9, 0.436], [0, 0, 1]], dtype=np.float32
)


def _entries(answer_vec: np.ndarray | None) -> dict[str, tuple[int, float]]:
    payload = build_payload(_VOCAB, _MATRIX, "chawal", "hi-en", _DAY, answer_vec=answer_vec)
    words = {w: payload["words"][_word_hash(w, payload["salt"])] for w in _VOCAB}
    return {w: (rank, dequantize(q)) for w, (rank, q) in words.items()}


def test_words_are_ranked_by_meaning_and_the_answer_stays_first() -> None:
    entries = _entries(_MATRIX[2])
    assert sorted(entries, key=lambda w: entries[w][0]) == [
        "chawal", "rice", "bread", "chashma", "cloud",
    ]  # fmt: skip
    assert _entries(None)["chashma"][0] == 2


def test_only_the_answer_shows_full_similarity() -> None:
    entries = _entries(_MATRIX[2])
    assert round(entries["chawal"][1], 3) == 1.0
    assert round(entries["rice"][1], 3) == 0.99


def test_every_scheduled_answer_has_a_meaning() -> None:
    meanings = load_answer_meanings("hi-en")
    assert set(load_schedule("hi-en", v2_schedule_path("hi-en"))) == set(meanings)
    assert all(m.strip() for m in meanings.values())
    assert load_answer_meanings("en") == {}
