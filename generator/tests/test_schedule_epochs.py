from __future__ import annotations

"""
Schedule epoch 2 (config.EPOCH2_START): model-generated secrets from 2026-12-18.

The invariants that matter:
  - every date before EPOCH2_START maps to exactly the secret/clue it always had, so
    payloads already published to mindmeld-payloads can never change;
  - epoch 2 starts at line 1 of secrets_{lang}_v2.txt on EPOCH2_START;
  - no secret repeats within 365 days across the epoch-1 -> epoch-2 boundary, for the
    whole first 180-day run of epoch 2;
  - the v2 files pass the same validators as v1 (vocab membership, blocklists, pairing,
    clue count, spoiler gate).
"""

from datetime import date, timedelta

import pytest
from build_packs import aliases_for_secret, clue_leak_reason
from clues import clue_for_date, load_clues, v2_clues_path
from config import EPOCH2_START, START_DATE
from schedule import load_schedule, secret_for_date, v2_schedule_path, validate_schedule
from vocab import load_en_vocab, load_hien_vocab

LANGS = ("en", "hi-en")
V2_DAYS = 180


@pytest.mark.parametrize("lang", LANGS)
def test_dates_before_epoch2_are_unchanged(lang: str) -> None:
    """None-form dispatch == the old explicit-list mapping for every pre-epoch-2 date."""
    v1, v1_clues = load_schedule(lang), load_clues(lang)
    d = START_DATE
    while d < EPOCH2_START:
        assert secret_for_date(d, lang) == secret_for_date(d, lang, v1), d
        assert clue_for_date(d, lang) == clue_for_date(d, lang, v1_clues), d
        d += timedelta(days=1)


@pytest.mark.parametrize("lang", LANGS)
def test_published_dates_spot_check(lang: str) -> None:
    """Pinned values for dates that are live in mindmeld-payloads."""
    expected = {"en": {date(2026, 6, 12): "ocean", date(2026, 11, 30): "lightning"},
                "hi-en": {date(2026, 6, 12): "samunder", date(2026, 11, 30): "bijli"}}[lang]
    for d, word in expected.items():
        assert secret_for_date(d, lang) == word


@pytest.mark.parametrize("lang", LANGS)
def test_epoch2_starts_at_line_one(lang: str) -> None:
    v2, v2_clues = load_schedule(lang, v2_schedule_path(lang)), load_clues(lang, v2_clues_path(lang))
    assert secret_for_date(EPOCH2_START, lang) == v2[0]
    assert secret_for_date(EPOCH2_START + timedelta(days=V2_DAYS - 1), lang) == v2[V2_DAYS - 1]
    assert clue_for_date(EPOCH2_START, lang) == v2_clues[0]
    assert secret_for_date(EPOCH2_START - timedelta(days=1), lang) != v2[0]


def test_v2_files_shape() -> None:
    en = load_schedule("en", v2_schedule_path("en"))
    hi = load_schedule("hi-en", v2_schedule_path("hi-en"))
    assert len(en) == len(hi) == V2_DAYS
    assert len(set(en)) == len(en) and len(set(hi)) == len(hi)
    for lang, sched in (("en", en), ("hi-en", hi)):
        assert len(load_clues(lang, v2_clues_path(lang))) == len(sched)


@pytest.mark.parametrize("lang", LANGS)
def test_no_repeat_within_365_days(lang: str) -> None:
    """For each of the first 180 epoch-2 days, the secret was not used in the prior 365."""
    for i in range(V2_DAYS):
        d = EPOCH2_START + timedelta(days=i)
        today = secret_for_date(d, lang)
        lookback = max(START_DATE, d - timedelta(days=365))
        prior = {secret_for_date(lookback + timedelta(days=k), lang)
                 for k in range((d - lookback).days)}
        assert today not in prior, f"{lang} {d}: {today!r} repeats within 365 days"


@pytest.mark.parametrize(("lang", "loader"), [("en", load_en_vocab), ("hi-en", load_hien_vocab)])
def test_v2_passes_schedule_validators(lang: str, loader) -> None:
    assert validate_schedule(lang, loader(), load_schedule(lang, v2_schedule_path(lang)))


@pytest.mark.parametrize("lang", LANGS)
def test_v2_spoiler_gate(lang: str) -> None:
    sched = load_schedule(lang, v2_schedule_path(lang))
    clues = load_clues(lang, v2_clues_path(lang))
    leaks = [
        f"{s}: {c!r} -> {r}"
        for s, c in zip(sched, clues, strict=True)
        if (r := clue_leak_reason(c, s, aliases_for_secret(s, lang))) is not None
    ]
    assert not leaks, "\n".join(leaks)


# Different words for one idea. The exact-word check above cannot see these.
_SAME_CONCEPT = {
    "en": [
        {"song", "music", "melody"}, {"hill", "mountain"}, {"buddy", "friend", "pal"},
        {"countryside", "village"}, {"happiness", "joy", "fun"}, {"rock", "stone"},
        {"evening", "night"}, {"darkness", "dark"}, {"law", "justice"},
        {"sleep", "dream"}, {"sorrow", "sadness"},
        {"road", "path"}, {"home", "house"}, {"plate", "platter"},
    ],
    "hi-en": [
        {"geet", "gaana", "sangeet"}, {"parbat", "pahad"}, {"yaar", "dost"}, {"dehat", "gaon"},
        {"khushi", "anand", "mazaa"}, {"chattan", "patthar"}, {"shaam", "raat"},
        {"kanoon", "insaaf"}, {"neend", "sapna"}, {"gham", "udaasi", "dukh"},
        {"sadak", "raasta"}, {"thaali", "thali", "platter"},
    ],
}


@pytest.mark.parametrize("lang", ["en", "hi-en"])
def test_no_concept_repeat_within_365_days(lang: str) -> None:
    last: dict[int, tuple[date, str]] = {}
    d = START_DATE
    repeats = []
    while d < EPOCH2_START + timedelta(days=V2_DAYS):
        secret = secret_for_date(d, lang)
        for i, group in enumerate(_SAME_CONCEPT[lang]):
            if secret in group:
                if i in last and (d - last[i][0]).days < 365 and d >= EPOCH2_START:
                    repeats.append(f"{d} {secret} repeats {last[i][1]} ({last[i][0]})")
                last[i] = (d, secret)
        d += timedelta(days=1)
    assert not repeats, "\n".join(repeats)
