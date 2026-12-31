from __future__ import annotations

"""Frequent Hindi words and the loose spelling match (no model load, no network)."""

import json
from datetime import date, timedelta
from pathlib import Path

import numpy as np
import pytest
from wordfreq import top_n_list

import payload as payload_module
from build_hindi_vocab import build_rows, load_blocked_devanagari, same_word_key, without_nukta
from normalize import LOOSE_PREFIX, load_alias_map, loose_fold, normalize
from payload import _word_hash, build_pack_payload
from profanity import load_en_profanity, load_hi_profanity, load_hint_blocklist
from romanize import romanize
from schedule import load_schedule, schedule_path
from vocab import (
    VOCAB_DIR,
    _filter_en_for_hien,
    apply_devanagari_patch,
    load_alias_spellings,
    load_answer_forms,
    load_both_languages,
    load_en_vocab,
    load_hien_vocab,
    load_hindi_frequency,
    load_lookalikes,
)

_FIXTURE = Path(__file__).parent.parent / "evals" / "fixtures_loose_fold.json"
_APP_FIXTURE = Path(__file__).parents[2] / "app" / "test" / "fixtures" / "loose_fold_fixture.json"


@pytest.mark.parametrize(
    ("devanagari", "expected"),
    [
        ("सूरज", "sooraj"),
        ("कमरा", "kamra"),
        ("ज़मीन", "zameen"),
        ("पेड़", "ped"),
        ("अच्छा", "achha"),
        ("मित्र", "mitra"),
        ("लंबा", "lamba"),
        ("abc", None),
    ],
)
def test_romanize(devanagari: str, expected: str | None) -> None:
    assert romanize(devanagari) == expected


def test_build_rows_skips_blocked_curated_and_english_spellings() -> None:
    # Curated "gaana", a blocked word, "ran" (also English), a duplicate, not Hindi.
    rows = build_rows(["सूरज", "गाना", "चूत", "रन", "सूरज", "2024"])
    assert rows == [("sooraj", "सूरज")]
    assert build_rows(["मन"]) == [("man", "मन")]  # listed: the Hindi word wins


def test_build_rows_blocks_by_devanagari() -> None:
    # The first two match no spelling on the Hinglish blocklists. "badlaav" (change) is fine.
    assert build_rows(["चुदाई", "सेक्स", "दंगा", "बदलाव"]) == [("badlaav", "बदलाव")]


def test_spellings_of_one_word_are_merged_but_real_words_are_not() -> None:
    # Curated zindagi / accha / nahi / shehar already cover these.
    assert build_rows(["जिंदगी", "अच्छा", "नहीं", "शहर"]) == []
    # Less / work, sister-in-law title / brother: different words.
    assert same_word_key("kam") != same_word_key("kaam")
    assert same_word_key("bai") != same_word_key("bhai")


def test_animal_and_object_words_are_allowed_but_slurs_are_not() -> None:
    allowed = {"kutta", "kutte", "ullu", "suar", "suwar", "pataka", "patakha"}
    assert not allowed & load_hi_profanity()
    assert {"kutti", "kuttiya", "chamar", "saala", "harami"} <= load_hi_profanity()
    assert {"kutta", "kutte", "ullu", "suar"} <= {normalize(w) for w in load_hindi_frequency()}


def test_a_hindi_word_is_listed_once_under_its_everyday_spelling() -> None:
    assert build_rows(["सूरज"], [("suraj", "सूरज")]) == [("suraj", "सूरज")]
    words = load_hindi_frequency().values()
    assert len(set(words)) == len(words)


def test_respellings_of_listed_words_are_not_added_again() -> None:
    # Curated: chawal, zaroor.
    assert build_rows(["चावल", "जरूर"]) == []
    # Different words that differ only in vowel length stay.
    kept = build_rows(["तक"], [("taak", "ताक")])
    assert kept == [("taak", "ताक"), ("tak", "तक")]


def test_committed_list_is_clean() -> None:
    words = load_hindi_frequency()
    assert len(words) > 4000
    blocked = {normalize(b) for b in load_en_profanity() | load_hi_profanity()}
    assert not {w for w in words if normalize(w) in blocked}
    exact, prefixes = load_blocked_devanagari()
    bare = [without_nukta(d) for d in words.values()]
    assert not [d for d in bare if d in exact or d.startswith(prefixes)]
    english = set(_filter_en_for_hien(load_en_profanity())) - load_both_languages()
    assert not words.keys() & english


def test_frequent_words_are_guessable_and_embedded_from_devanagari() -> None:
    vocab = load_hien_vocab()
    embedded = dict(zip(vocab, apply_devanagari_patch(vocab), strict=True))
    assert embedded["suraj"] == "सूरज"
    assert embedded["zindagi"] == "zindagi"  # curated words keep their tuned spelling


def test_loose_fold_matches_the_shared_fixture() -> None:
    cases = json.loads(_FIXTURE.read_text(encoding="utf-8"))
    assert {w: loose_fold(w) for w in cases} == cases
    if _APP_FIXTURE.exists():
        assert _APP_FIXTURE.read_bytes() == _FIXTURE.read_bytes()


def test_payload_loose_entries_and_hints(monkeypatch: pytest.MonkeyPatch) -> None:
    vocab = ["zindagi", "dost", "sooraj", "life", "friend", *(f"word{c}" for c in "abcdefgh")]
    monkeypatch.setattr(payload_module, "load_hindi_frequency", lambda: {"sooraj": "सूरज"})
    # "sooraj" is the nearest word to the secret, so it would be the first hint if it were allowed.
    angles = np.linspace(0, 1.2, len(vocab))
    angles[2] = 0.01
    matrix = np.stack([np.cos(angles), np.sin(angles)], axis=1).astype(np.float32)
    p = build_pack_payload(vocab, matrix, "zindagi", "hi-en", "test-001", "test", 1, clue="x")

    def loose(word: str) -> list[int] | None:
        return p["alt"].get(_word_hash(LOOSE_PREFIX + loose_fold(word), p["salt"]))

    assert loose("jindagi") == p["words"][_word_hash("zindagi", p["salt"])]
    assert loose("dosth") == p["words"][_word_hash("dost", p["salt"])]
    assert loose("suraj") == p["words"][_word_hash("sooraj", p["salt"])]
    assert loose("frend") is None  # English words get no loose match
    assert "sooraj" not in {word for _, word in p["hints"]}


def test_no_alias_spelling_is_also_its_own_word() -> None:
    """An alias that is also a listed word gives one word two ranks, or gives it another word's."""
    owners: dict[str, set[str]] = {}
    for word in load_hindi_frequency():
        owners.setdefault(normalize(word), set()).add(word)
    assert not set(load_alias_spellings()) & load_hindi_frequency().keys()
    clashes = [a for a, word in load_alias_map().items() if owners.get(a, {word}) != {word}]
    assert clashes == []


def test_scheduled_answers_have_one_entry() -> None:
    """Typing another spelling of the answer must win, not rank #2 (thali / thaali)."""
    from schedule import secret_for_date
    from vocab import load_alias_spellings

    def key(word: str) -> str:
        return same_word_key(normalize(word))

    # roof / chat, work / less, mango / the English word
    different_words = {("chhat", "chat"), ("kaam", "kam"), ("aam", "am")}
    vocab = load_hien_vocab()
    assert set(vocab).isdisjoint(load_alias_spellings())
    answers = {secret_for_date(date(2026, 12, 29) + timedelta(days=i), "hi-en") for i in range(169)}
    doubles = {(a, w) for a in answers for w in vocab if w != a and key(w) == key(a)}
    assert doubles == different_words


def test_a_blocked_word_stays_out_with_or_without_the_nukta_dot() -> None:
    assert "=उत्पीड़न" in (VOCAB_DIR / "blocklist_devanagari_stems.txt").read_text(encoding="utf-8")
    assert without_nukta("उत्पीड़न") == without_nukta("उत्पीडन")
    assert build_rows(["उत्पीडन", "उत्पीड़न", "बदलाव"]) == [("badlaav", "बदलाव")]


def test_another_spelling_of_a_blocked_word_stays_out() -> None:
    assert "तम्बाकू" in load_blocked_devanagari()[0]
    assert build_rows(["तंबाकू", "बदलाव"]) == [("badlaav", "बदलाव")]
    assert not {"tambaaku", "gaaliyaan"} & set(load_hindi_frequency())


def test_a_spelling_that_folds_to_a_blocked_word_finds_nothing(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    vocab = ["zindagi", "dost", "sooraj", *(f"word{c}" for c in "abcdefgh")]
    monkeypatch.setattr(payload_module, "load_hindi_frequency", lambda: {"sooraj": "सूरज"})
    monkeypatch.setattr(payload_module, "load_hi_profanity", lambda: frozenset({"suraz"}))
    matrix = np.eye(len(vocab), dtype=np.float32)
    p = build_pack_payload(vocab, matrix, "zindagi", "hi-en", "test-001", "test", 1, clue="x")
    key = _word_hash(LOOSE_PREFIX + loose_fold("suraz"), p["salt"])
    assert loose_fold("suraz") == loose_fold("sooraj")
    assert key not in p["alt"]


# English words close enough to an answer to count as a spelling of it.
_RESPELLINGS = {
    *("allo", "alo", "atta", "az", "baalcony", "dup", "fal", "mu", "mun", "peeta"),
    *("buss", "gass", "glas", "gobi", "killa", "nay", "rajah"),
}


def test_no_unrelated_english_word_wins_through_a_loose_spelling() -> None:
    """If this fails after a new answer, add the word to vocab/hi-en-lookalikes.txt."""
    known = set(load_hien_vocab()) | set(load_alias_map())
    blocked = load_en_profanity() | load_hi_profanity()
    answers: dict[str, set[str]] = {}
    paths = [schedule_path("hi-en", epoch) for epoch in (2, 3)]
    scheduled = [answer for path in paths for answer in load_schedule("hi-en", path)]
    for answer in scheduled:
        for form in (answer, *load_answer_forms("hi-en").get(answer, [])):
            answers.setdefault(loose_fold(form), set()).add(normalize(form))
    winners = {
        w
        for w in {*top_n_list("en", 50_000), *load_en_vocab()}
        if w.isascii() and w.isalpha() and w not in known | blocked and normalize(w) not in known
        if loose_fold(w) in answers and normalize(w) not in answers[loose_fold(w)]
    }
    assert winners <= _RESPELLINGS


def test_returned_words_are_guessable_and_the_rest_stay_out() -> None:
    """2026-12-28: ordinary words lost to the safety screen came back, for guessing only."""
    path = Path(__file__).parents[1] / "evals/reports/hinglish_safety_screen_2026-12-27.json"
    screen = json.loads(path.read_text(encoding="utf-8"))["returned_2026_12_28"]
    words = load_hindi_frequency().keys()  # never hints: test_payload_loose_entries_and_hints
    assert "jel" in words
    assert "khoon" in load_hien_vocab() and "khoon" in load_hint_blocklist()
    assert screen["returned"].keys() - words == screen["listed_under_another_spelling"].keys()
    assert {"saza", "nafrat", "beimaan", "jang"} <= words
    kept_out = {*screen["stay_out_abuse_or_sexual"], *screen["stay_out_english_word_blocked"]}
    assert kept_out.isdisjoint(words)


def test_english_lookalikes_are_neither_hindi_rows_nor_hints(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    assert {"go", "tally"} <= set(load_lookalikes())
    assert build_rows(["गो", "बदलाव"]) == [("badlaav", "बदलाव")]
    vocab = ["zindagi", "dost", "tally", "life", "friend", *(f"word{c}" for c in "abcdefgh")]
    angles = np.linspace(0, 1.2, len(vocab))
    angles[2] = 0.01  # nearest to the secret, so the first hint if it were allowed
    matrix = np.stack([np.cos(angles), np.sin(angles)], axis=1).astype(np.float32)
    p = build_pack_payload(vocab, matrix, "zindagi", "hi-en", "test-001", "test", 1, clue="x")
    assert p["words"][_word_hash("tally", p["salt"])][0] == 2
    assert "tally" not in {word for _, word in p["hints"]}
