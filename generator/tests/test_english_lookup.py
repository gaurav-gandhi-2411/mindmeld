from __future__ import annotations

"""A common English word must not be taken for a different Hindi word (no model load)."""

from datetime import date
from functools import lru_cache

import numpy as np
from wordfreq import top_n_list

from normalize import LOOSE_PREFIX, loose_fold, normalize
from payload import _word_hash, build_payload
from profanity import load_en_profanity, load_hi_profanity
from schedule import secret_for_date
from vocab import (
    load_both_languages,
    load_hien_vocab,
    load_hindi_frequency,
    load_lookalikes,
    parse_hinglish_file,
)

COMMON_ENGLISH = 20_000
_DAY = date(2027, 2, 1)


@lru_cache(maxsize=1)
def lookups() -> dict[str, str]:
    """{common English word: vocabulary word it is taken for}, in the app's lookup order."""
    vocab = load_hien_vocab()
    vectors = np.random.default_rng(42).normal(size=(len(vocab), 8)).astype(np.float32)
    vectors /= np.linalg.norm(vectors, axis=1, keepdims=True)
    payload = build_payload(vocab, vectors, secret_for_date(_DAY, "hi-en"), "hi-en", _DAY)
    salt, words, alt = payload["salt"], payload["words"], payload["alt"]
    accepts = set(payload["accepts"])
    hashes = ((word, _word_hash(word, salt)) for word in vocab)
    by_rank = {words[h][0]: word for word, h in hashes if h not in accepts}
    found = {}
    for word in top_n_list("en", COMMON_ENGLISH):
        if not (word.isascii() and word.isalpha() and len(word) > 1):
            continue
        typed, folded = _word_hash(word, salt), _word_hash(normalize(word), salt)
        loose = _word_hash(LOOSE_PREFIX + loose_fold(word), salt)
        entries = [words.get(typed), alt.get(typed), words.get(folded), alt.get(folded)]
        entries.append(alt.get(loose))
        if entry := next((e for e in entries if e), None):
            found[word] = by_rank[entry[0]]
    return found


def mistaken() -> dict[str, str]:
    """{English word: Hindi word} for every unlisted word that lands on a Hindi one."""
    hindi = {w for w, _ in parse_hinglish_file()} | load_hindi_frequency().keys()
    listed = load_both_languages()
    return {w: got for w, got in lookups().items() if got in hindi and w not in listed}


def test_common_english_words_are_not_taken_for_hindi_words() -> None:
    """To fix a failure, list the word: hi-en-lookalikes.txt if the English meaning should win,
    hi-en-both-languages.txt if Hinglish players really write the Hindi word that way."""
    assert mistaken() == {}


def test_short_english_words_have_their_own_entry() -> None:
    short = ("my", "we", "go", "of", "up")
    assert [lookups()[w] for w in short] == list(short)


def test_the_two_lists_do_not_overlap_and_hold_no_blocked_word() -> None:
    lookalikes = set(load_lookalikes())
    assert not lookalikes & load_both_languages()
    assert not lookalikes & (load_en_profanity() | load_hi_profanity())


def test_common_hindi_words_keep_their_meaning_when_spelled_like_english() -> None:
    expected = {
        "hum": "hum", "ham": "hum", "gala": "gala", "main": "main", "log": "log", "par": "par",
        "mat": "mat", "sun": "sun", "the": "the", "jan": "jaan", "kai": "kai", "are": "are",
        "mile": "milen", "banana": "banaana", "niche": "neeche", "man": "man", "he": "hai",
        "maine": "mainne", "tune": "toone", "per": "par", "thin": "thin",
    }  # fmt: skip
    hindi = {w for w, _ in parse_hinglish_file()} | load_hindi_frequency().keys()
    assert {w: lookups().get(w) for w in expected} == expected
    assert set(expected.values()) - {"thin"} <= hindi


def test_words_that_used_to_give_another_word_have_their_own_entry() -> None:
    """theen gave thin, chala gave chhala (blister), chhoti gave choti (braid)."""
    rows = load_hindi_frequency()
    expected = {
        "theen": "थीं", "chala": "चला", "chhoti": "छोटी", "chhala": "छाला",
        "choti": "चोटी", "thi": "थी",
    }  # fmt: skip
    assert {word: rows.get(word) for word in expected} == expected
