from __future__ import annotations

"""The simulated players must meet the same rules as a real player, and never see the answer."""

import inspect
import json
import re
import sys
from datetime import date
from pathlib import Path

import numpy as np
import pytest

from payload import build_payload

sys.path.insert(0, str(Path(__file__).parents[1] / "evals" / "solvers"))
import analyse  # noqa: E402
import play_batch  # noqa: E402
import solver_b_local  # noqa: E402
from game import MAX_TURNS, Game, closeness_percent  # noqa: E402

VOCAB = ["ocean", "sea", "water", "table", "chair", "window", "garden", "pencil"]


@pytest.fixture
def payload() -> dict:
    matrix = np.eye(len(VOCAB), 16, dtype=np.float32)
    matrix[:, 0] = np.linspace(1.0, 0.1, len(VOCAB))
    matrix /= np.linalg.norm(matrix, axis=1, keepdims=True)
    return build_payload(VOCAB, matrix, "ocean", "en", date(2027, 1, 1), clue="Salty and deep")


def test_rejected_and_repeated_words_cost_nothing(payload: dict) -> None:
    game = Game(payload)
    assert game.guess("sea") is not None
    assert game.guess("sea") is None
    assert game.guess("notaword") is None
    assert len(game.guesses) == 1 and len(game.rejected) == 2


def test_the_answer_wins_and_ends_the_game(payload: dict) -> None:
    game = Game(payload)
    game.guess("table")
    assert not game.over
    assert game.guess("Ocean ") == 1
    assert game.won and game.over


def test_game_ends_at_the_turn_cap(payload: dict) -> None:
    game = Game(payload, [("x", 100 + i) for i in range(MAX_TURNS)])
    assert game.over and not game.won


@pytest.mark.parametrize(("rank", "n", "want"), [(1, 1000, 100), (1000, 1000, 0), (2, 55000, 94)])
def test_closeness_matches_the_app(rank: int, n: int, want: int) -> None:
    assert closeness_percent(rank, n) == want


def test_players_never_see_the_answer(payload: dict, capsys: pytest.CaptureFixture[str]) -> None:
    game = Game(payload)
    game.guess("sea")
    text = solver_b_local.prompt(game, payload["clue"], [])
    play_batch.show([game])
    for shown in (text, capsys.readouterr().out):
        assert "Salty and deep" in shown and "sea: #" in shown
        assert "ocean" not in shown.lower()
        assert payload["date"] not in shown


def test_model_that_never_gives_a_usable_word_stops(
    payload: dict, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(solver_b_local, "ask", lambda *_: "zzzz")
    game = Game(payload)
    assert solver_b_local.play(game, "clue", "en", "any", 1) is False
    assert json.dumps(game.guesses) == "[]"


@pytest.mark.parametrize(
    ("lang", "hindi_prompt", "asks_for_hindi"),
    [("en", "hindi", False), ("hi-en", "loose", False), ("hi-en", "hindi", True)],
)
def test_hinglish_players_are_told_to_guess_in_hindi(
    payload: dict,
    monkeypatch: pytest.MonkeyPatch,
    lang: str,
    hindi_prompt: str,
    asks_for_hindi: bool,
) -> None:
    sent: list[str] = []

    def ask(_model: str, messages: list[dict], *_: object) -> str:
        sent.extend(m["content"] for m in messages)
        return "ocean"

    monkeypatch.setattr(solver_b_local, "ask", ask)
    assert solver_b_local.play(Game(payload), "clue", lang, "any", 1, hindi_prompt)
    assert ("Every guess must be a Hindi word" in sent[0]) is asks_for_hindi
    assert ("one Hindi word in English letters" in sent[1]) is asks_for_hindi


def test_hindi_prompt_is_the_default() -> None:
    assert inspect.signature(solver_b_local.play).parameters["hindi_prompt"].default == "hindi"


def test_hindi_prompt_names_no_scheduled_answer() -> None:
    vocab = Path(__file__).parents[1] / "vocab"
    answers = {
        word
        for file in vocab.glob("secrets_hi-en*.txt")
        for word in file.read_text(encoding="utf-8").splitlines()
        if not word.startswith("#")
    }
    assert len(answers) > 200  # the lists were found
    prompt = " ".join(solver_b_local.HINDI_PROMPTS["hindi"])
    assert not answers & set(re.findall("[a-z]+", prompt.lower()))


def test_spearman_handles_ties_and_order() -> None:
    x = np.array([1.0, 2.0, 2.0, 4.0])
    assert analyse.spearman(x, x) == pytest.approx(1.0)
    assert analyse.spearman(x, -x) == pytest.approx(-1.0)
    assert analyse.average_ranks(x).tolist() == [1.0, 2.5, 2.5, 4.0]


def test_sample_takes_equally_from_easy_middling_and_hard_days() -> None:
    rows = [
        {"solver": "A", "lang": "en", "date": f"d{i:02d}", "won": True, "turns": i}
        for i in range(1, 19)
    ]
    days = analyse.sample(rows, 6)["en"]
    assert len(set(days)) == 6
    groups = [(int(d[1:]) - 1) // 6 for d in days]
    assert groups == [0, 0, 1, 1, 2, 2]
