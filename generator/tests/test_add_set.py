from __future__ import annotations

"""add_set.py puts new days into the payloads repo. It must never change a published one."""

import json
import shutil
from datetime import date, timedelta
from pathlib import Path

import numpy as np
import pytest

import add_set
from payload import build_payload, write_payload
from schedule import epoch_for_date

_WORDS = ["ocean", "sea", "wave", "river", "boat"]
_ANGLES = np.array([0.0, 0.2, 0.4, 0.6, 0.8])
_MATRIX = np.stack([np.cos(_ANGLES), np.sin(_ANGLES)], axis=1).astype(np.float32)
_PUBLISHED = date(2027, 6, 15)
_NEW = [date(2027, 6, 16), date(2027, 6, 17)]


def _write(root: Path, lang: str, day: date, clue: str = "salty") -> None:
    write_payload(build_payload(_WORDS, _MATRIX, "ocean", lang, day, clue=clue), root, lang, day)


@pytest.fixture
def dirs(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> tuple[Path, Path, Path]:
    monkeypatch.setattr(add_set, "secret_for_date", lambda day, lang: "ocean")
    monkeypatch.setattr(add_set, "NO_REPEAT_DAYS", 0)  # one answer keeps the builds small
    repo, a, b = (tmp_path / n for n in ("repo", "a", "b"))
    langs = {}
    for lang in add_set.LANGS:
        _write(repo, lang, _PUBLISHED)
        name = f"{lang}/{_PUBLISHED}.json.gz"
        size = (repo / name).stat().st_size
        langs[lang] = {"days": [{"date": str(_PUBLISHED), "file": name, "bytes": size}]}
        for day in _NEW:
            _write(a, lang, day)
            _write(b, lang, day)
    (repo / "manifest.json").write_text(json.dumps({"v": 1, "langs": langs}), encoding="utf-8")
    return repo, a, b


def test_new_days_are_added_and_listed(dirs: tuple[Path, Path, Path]) -> None:
    repo, a, b = dirs
    old = (repo / "en" / f"{_PUBLISHED}.json.gz").read_bytes()
    assert add_set.problems(repo, a, b, 2) == []
    assert add_set.add(repo, a) == 4
    assert (repo / "en" / f"{_PUBLISHED}.json.gz").read_bytes() == old
    for lang, section in json.loads((repo / "manifest.json").read_text())["langs"].items():
        assert [d["date"] for d in section["days"]] == [str(d) for d in (_PUBLISHED, *_NEW)]
        assert all((repo / d["file"]).stat().st_size == d["bytes"] for d in section["days"])
        assert section["days"][0]["file"].startswith(f"{lang}/")


def test_a_published_day_is_never_replaced(dirs: tuple[Path, Path, Path]) -> None:
    repo, a, b = dirs
    shutil.copytree(a, repo, dirs_exist_ok=True)
    assert any("already published" in p for p in add_set.problems(repo, a, b, 2))


def test_builds_that_differ_are_refused(dirs: tuple[Path, Path, Path]) -> None:
    repo, a, b = dirs
    _write(b, "en", _NEW[0], clue="wet")
    assert add_set.problems(repo, a, b, 2) == [f"en/{_NEW[0]}.json.gz: the two builds differ"]


def test_a_gap_or_a_missing_language_is_refused(dirs: tuple[Path, Path, Path]) -> None:
    repo, a, b = dirs
    for root in (a, b):
        (root / "en" / f"{_NEW[0]}.json.gz").unlink()
    found = add_set.problems(repo, a, b, 2)
    assert "en: days must follow 2027-06-15 without a gap" in found
    assert "en: 1 days, expected 2" in found
    assert "the languages do not cover the same days" in found
    shutil.rmtree(a / "hi-en")
    assert "hi-en: the two builds do not hold the same days" in add_set.problems(repo, a, b, 2)


def test_a_wrong_answer_or_blocked_hint_is_refused(
    dirs: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    repo, a, b = dirs
    monkeypatch.setattr(add_set, "secret_for_date", lambda day, lang: "river")
    monkeypatch.setattr(add_set, "blocked_words", lambda lang: frozenset({"sea"}))
    found = add_set.problems(repo, a, b, 2)
    assert any("not the scheduled answer" in p for p in found)
    assert any("sea at rank" in p for p in found)


def test_builds_with_different_days_or_a_misnamed_file_are_refused(
    dirs: tuple[Path, Path, Path],
) -> None:
    repo, a, b = dirs
    for root in (a, b):
        first, second = (root / "en" / f"{d}.json.gz" for d in _NEW)
        first.write_bytes(second.read_bytes())
    assert f"en/{_NEW[0]}.json.gz: holds another day or language" in add_set.problems(repo, a, b, 2)
    (b / "hi-en" / f"{_NEW[1]}.json.gz").unlink()
    assert "hi-en: the two builds do not hold the same days" in add_set.problems(repo, a, b, 2)


@pytest.mark.parametrize(
    ("clue", "problem"),
    [(" ", "empty clue"), ("Durga maa ki sawari", "blocked word or phrase in the clue")],
)
def test_an_empty_or_blocked_clue_is_refused(
    dirs: tuple[Path, Path, Path], clue: str, problem: str
) -> None:
    repo, a, b = dirs
    for root in (a, b):
        _write(root, "hi-en", _NEW[0], clue=clue)
    assert add_set.problems(repo, a, b, 2) == [f"hi-en/{_NEW[0]}.json.gz: {problem}"]


def test_a_guess_only_hint_stops_the_command_and_nothing_is_written(
    dirs: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture
) -> None:
    repo, a, b = dirs
    before = {p: p.read_bytes() for p in repo.rglob("*") if p.is_file()}
    monkeypatch.setattr("sys.argv", ["add_set.py", str(repo), str(a), str(b), "2"])
    real = add_set.load_hint_blocklist
    monkeypatch.setattr(add_set, "load_hint_blocklist", lambda: frozenset(_WORDS))
    assert add_set.main() == 1
    assert "guess-only hint" in capsys.readouterr().out
    assert {p: p.read_bytes() for p in repo.rglob("*") if p.is_file()} == before
    monkeypatch.setattr(add_set, "load_hint_blocklist", real)
    assert add_set.main() == 0
    assert "added 4 files" in capsys.readouterr().out


def test_an_answer_used_within_a_year_is_refused(
    dirs: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    """Without the next set's words, the schedule silently starts the last set over."""
    repo, a, b = dirs
    monkeypatch.setattr(add_set, "NO_REPEAT_DAYS", 365)
    assert f"en/{_NEW[1]}.json.gz: repeats the answer of {_NEW[0]}" in add_set.problems(
        repo, a, b, 2
    )


@pytest.mark.parametrize("lang", add_set.LANGS)
def test_the_day_after_the_last_set_would_repeat_an_answer(lang: str) -> None:
    _, start = epoch_for_date(date(2099, 1, 1))
    past_the_end = start + timedelta(days=180)
    assert add_set._last_use(past_the_end, lang) == start
    assert add_set._last_use(past_the_end - timedelta(days=1), lang) is None
