from __future__ import annotations

"""Hinglish days are ranked against the English meaning of the answer."""

from datetime import date
from pathlib import Path

import numpy as np
import pytest

import build
import embeddings
import publish
from payload import _word_hash, build_payload, dequantize
from schedule import load_schedule, schedule_path, secret_for_date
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
    answers = {a for epoch in (2, 3) for a in load_schedule("hi-en", schedule_path("hi-en", epoch))}
    assert answers == set(meanings)
    assert all(m.strip() for m in meanings.values())
    assert load_answer_meanings("en") == {}


def test_answer_vectors_embeds_the_right_meanings(monkeypatch: pytest.MonkeyPatch) -> None:
    texts: list[list[str]] = []

    def fake_embed(words: list[str], *args: object, **kwargs: object) -> np.ndarray:
        texts.append(words)
        return np.arange(len(words), dtype=np.float32)[:, None]

    monkeypatch.setattr(embeddings, "embed_vocab", fake_embed)
    daily = embeddings.answer_vectors("hi-en")
    packs = embeddings.answer_vectors("hi-en", packs=True)
    assert texts == [
        list(load_answer_meanings("hi-en").values()),
        list(load_answer_meanings("hi-en", packs=True).values()),
    ]
    assert list(daily) == list(load_answer_meanings("hi-en"))
    assert "wicket" in packs and "wicket" not in daily


@pytest.mark.parametrize("module", ["build", "publish"])
def test_both_builders_pass_the_meaning(
    module: str, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    seen: list[object] = []
    marker = np.array([0.0, 1.0, 0.0], dtype=np.float32)

    def fake_build(*args: object, answer_vec: object = None, **kwargs: object) -> dict:
        seen.append(answer_vec)
        raise KeyboardInterrupt  # stop before any file is written

    day = date(2027, 1, 7)
    vectors = {secret_for_date(day, "hi-en"): marker}
    monkeypatch.setitem(build.LANG_LOADERS, "hi-en", lambda: list(_VOCAB))
    for name, value in {
        "validate_schedule": lambda *a, **k: None,
        "embed_vocab": lambda *a, **k: _MATRIX,
        "answer_vectors": lambda lang: vectors,
        "build_payload": fake_build,
    }.items():
        home = {"validate_schedule": "schedule", "build_payload": "payload"}.get(name, "embeddings")
        monkeypatch.setattr(f"{home}.{name}", value)
        monkeypatch.setattr(build, name, value)
    args = ["--langs", "hi-en", "--start-date", day.isoformat(), "--days", "1"]
    monkeypatch.setattr("sys.argv", ["build.py", *args, "--out", str(tmp_path)])
    with pytest.raises(KeyboardInterrupt):
        if module == "build":
            build.main()
        else:
            publish._run_build(out_dir=tmp_path, langs=["hi-en"], start=day, days=1)
    assert seen == [marker]
