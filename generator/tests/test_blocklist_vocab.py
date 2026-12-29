from __future__ import annotations

"""
The expanded blocklist (profanity_*.txt + vendored LDNOOBW + curated supplements) must
be applied when vocab is LOADED, so guessable vocab, hints and secret validation -- which
all derive from the loaded vocab -- can never contain a blocklisted word.

Uses the real committed vocab files and a seeded random embedding matrix (no model load,
no network).
"""

import numpy as np
import pytest

from archive_check import blocked_words
from payload import build_payload
from profanity import load_en_profanity, load_hi_profanity, load_hint_blocklist, load_identity_words
from schedule import load_schedule, validate_schedule
from vocab import load_en_vocab, load_hien_vocab, load_lookalikes

# Words a prior audit found in en.txt that the original blocklist missed.
_AUDIT_WORDS = ["nazi", "nazis", "hitler", "negro", "negroes", "pedophile", "molester", "fetish"]
_AUDIT_WORDS += ["hooker", "naked", "boobs", "cum", "anal"]


@pytest.fixture(scope="module")
def en_vocab() -> list[str]:
    return load_en_vocab()


@pytest.fixture(scope="module")
def hien_vocab() -> list[str]:
    return load_hien_vocab()


def test_union_blocklists_include_all_sources() -> None:
    en, hi = load_en_profanity(), load_hi_profanity()
    assert {"nazi", "hitler", "ass"} <= en  # supplement + original/LDNOOBW
    assert {"gandu", "chamar", "bhangi", "randi"} <= hi
    assert "sexual" in en  # LDNOOBW-only entry


@pytest.mark.parametrize("word", _AUDIT_WORDS)
def test_audit_words_absent_from_both_vocabs(
    word: str, en_vocab: list[str], hien_vocab: list[str]
) -> None:
    assert word not in en_vocab
    assert word not in hien_vocab


def test_no_blocklisted_word_in_en_vocab(en_vocab: list[str]) -> None:
    assert not set(en_vocab) & load_en_profanity()


def test_no_blocklisted_word_in_hien_vocab(hien_vocab: list[str]) -> None:
    assert not set(hien_vocab) & (load_en_profanity() | load_hi_profanity())


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_committed_schedule_still_validates(
    lang: str, en_vocab: list[str], hien_vocab: list[str]
) -> None:
    vocab = en_vocab if lang == "en" else hien_vocab
    assert validate_schedule(lang, vocab, load_schedule(lang))


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_hints_come_only_from_loaded_vocab(
    lang: str, en_vocab: list[str], hien_vocab: list[str]
) -> None:
    from datetime import date

    vocab = en_vocab if lang == "en" else hien_vocab
    secret = load_schedule(lang)[0]
    rng = np.random.default_rng(42)
    matrix = rng.standard_normal((len(vocab), 16)).astype(np.float32)
    matrix /= np.linalg.norm(matrix, axis=1, keepdims=True)
    payload = build_payload(vocab, matrix, secret, lang, date(2026, 11, 1))
    blocklist = load_en_profanity() | (load_hi_profanity() if lang == "hi-en" else frozenset())
    hint_words = [w for _rank, w in payload["hints"]]
    assert hint_words
    assert set(hint_words) <= set(vocab)
    assert not set(hint_words) & blocklist


def test_en_vocab_applies_union_en_hi_blocklist(en_vocab: list[str]) -> None:
    # India-first audience: EN vocab must also exclude HI-only entries (lauda, randi, ...).
    assert not set(en_vocab) & (load_en_profanity() | load_hi_profanity())


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_no_guess_acceptance_key_hashes_a_blocklisted_word(
    lang: str, en_vocab: list[str], hien_vocab: list[str]
) -> None:
    """Neither `words` nor `alt` (fold/alias-derived) may accept a blocklisted string."""
    from datetime import date

    from config import derive_salt
    from payload import _word_hash

    vocab = en_vocab if lang == "en" else hien_vocab
    day = date(2026, 11, 1)
    rng = np.random.default_rng(42)
    matrix = rng.standard_normal((len(vocab), 16)).astype(np.float32)
    matrix /= np.linalg.norm(matrix, axis=1, keepdims=True)
    payload = build_payload(vocab, matrix, load_schedule(lang)[0], lang, day)
    salt = derive_salt(day, lang)
    accepted = set(payload["words"]) | set(payload.get("alt", {}))
    blocked = {w: _word_hash(w, salt) for w in load_en_profanity() | load_hi_profanity()}
    leaked = sorted(w for w, h in blocked.items() if h in accepted)
    assert not leaked


# Seen as hints or close neighbours on unplayed days in the 2026-12-27 screen.
_VISIBLE_WORDS = ["cocaine", "marijuana", "slaughter", "stabbed", "gaza", "palestine", "orgasmic"]
# Forms of long-blocked words that were still accepted as guesses.
_VISIBLE_WORDS += ["assholes", "bastards", "sluts"]


@pytest.mark.parametrize("word", _VISIBLE_WORDS)
def test_screened_words_absent_from_both_vocabs(
    word: str, en_vocab: list[str], hien_vocab: list[str]
) -> None:
    assert word not in en_vocab
    assert word not in hien_vocab


def test_guess_only_words_can_be_guessed_but_are_never_hints(en_vocab: list[str]) -> None:
    from datetime import date

    guess_only = sorted(load_hint_blocklist() & set(en_vocab))
    assert "sword" in guess_only
    vocab = ["ocean", *guess_only[:40], "table", "window"]
    rng = np.random.default_rng(42)
    matrix = rng.standard_normal((len(vocab), 16)).astype(np.float32)
    matrix /= np.linalg.norm(matrix, axis=1, keepdims=True)
    payload = build_payload(vocab, matrix, "ocean", "en", date(2026, 11, 1))
    assert len(payload["words"]) == len(vocab)
    assert {w for _rank, w in payload["hints"]} <= {"table", "window"}


@pytest.mark.parametrize("lang", ["en", "hi-en"])
@pytest.mark.parametrize("epoch", [2, 3])
def test_no_blocked_word_in_a_clue(lang: str, epoch: int) -> None:
    import re

    from clues import clues_path, load_clues

    blocked = load_en_profanity() | load_hi_profanity()
    clues = load_clues(lang, clues_path(lang, epoch))
    assert not [c for c in clues if set(re.findall(r"[a-z]+", c.lower())) & blocked]


def test_identity_words_are_guessable_but_never_hints_or_answers(en_vocab: list[str]) -> None:
    identity = load_identity_words()
    assert {"lgbt", "queer", "muslim", "hindu", "pakistani", "dalit"} <= identity
    assert {"lgbt", "queer", "pakistani"} <= set(en_vocab)
    assert identity <= load_hint_blocklist()
    assert not identity & (load_en_profanity() | load_hi_profanity())
    with pytest.raises(ValueError, match="names a group of people"):
        validate_schedule("en", en_vocab, ["queer"])


def test_a_blocked_hindi_word_in_english_letters_is_never_a_hint() -> None:
    """2027-08-02 would have shown "rep", which is also how a blocked Hindi word is written."""
    guess_only = load_hint_blocklist() | set(load_lookalikes())
    assert "rep" in guess_only
    assert blocked_words("hi-en") & set(load_hien_vocab()) <= guess_only


def test_slurs_are_not_identity_words() -> None:
    slurs = {"chamar", "bhangi", "hijra", "faggots", "dykes", "negros", "jap", "japs", "whitey"}
    assert not slurs & load_identity_words()
    assert slurs <= load_en_profanity() | load_hi_profanity()
