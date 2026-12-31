from __future__ import annotations

"""
Schedule epochs 2 and 3 (config.EPOCH_STARTS): model-generated secrets from 2026-12-18.

The invariants that matter:
  - every date before EPOCH2_START maps to exactly the secret/clue it always had, so
    payloads already published to mindmeld-payloads can never change;
  - each later epoch starts at line 1 of its own file on its own start date;
  - no secret repeats within 365 days, across epochs, up to the end of the last one;
  - their files pass the same validators as v1 (vocab membership, blocklists, pairing,
    clue count, spoiler gate).
"""

from datetime import date, timedelta

import pytest

from build_packs import aliases_for_secret, clue_leak_reason
from clues import clue_for_date, clues_path, load_clues
from config import EPOCH2_START, EPOCH_STARTS, START_DATE
from schedule import load_schedule, schedule_path, secret_for_date, validate_schedule
from vocab import load_en_vocab, load_hien_vocab

LANGS = ("en", "hi-en")
DAYS = 180  # pairs in each set after the first
LATER = [e for e in EPOCH_STARTS if e > 1]
END = EPOCH_STARTS[max(EPOCH_STARTS)] + timedelta(days=DAYS)  # first day without a set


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


@pytest.mark.parametrize("epoch", LATER)
@pytest.mark.parametrize("lang", LANGS)
def test_each_epoch_runs_from_its_first_line_to_its_last(lang: str, epoch: int) -> None:
    start = EPOCH_STARTS[epoch]
    secrets = load_schedule(lang, schedule_path(lang, epoch))
    clues = load_clues(lang, clues_path(lang, epoch))
    days = [start + timedelta(days=i) for i in range(DAYS)]
    assert [secret_for_date(d, lang) for d in days] == secrets
    assert [clue_for_date(d, lang) for d in days] == clues
    assert secret_for_date(start - timedelta(days=1), lang) != secrets[0]


def test_sets_follow_each_other_without_a_gap() -> None:
    starts = [EPOCH_STARTS[e] for e in LATER]
    assert starts == [EPOCH2_START + timedelta(days=DAYS * i) for i in range(len(LATER))]


@pytest.mark.parametrize("epoch", LATER)
def test_later_files_shape(epoch: int) -> None:
    en = load_schedule("en", schedule_path("en", epoch))
    hi = load_schedule("hi-en", schedule_path("hi-en", epoch))
    assert len(en) == len(hi) == DAYS
    assert len(set(en)) == len(en) and len(set(hi)) == len(hi)


@pytest.mark.parametrize("lang", LANGS)
def test_no_repeat_within_365_days(lang: str) -> None:
    """From epoch 2 to the end of the last set, no secret was used in the prior 365 days."""
    for i in range((END - EPOCH2_START).days):
        d = EPOCH2_START + timedelta(days=i)
        today = secret_for_date(d, lang)
        lookback = max(START_DATE, d - timedelta(days=365))
        prior = {secret_for_date(lookback + timedelta(days=k), lang)
                 for k in range((d - lookback).days)}
        assert today not in prior, f"{lang} {d}: {today!r} repeats within 365 days"


@pytest.mark.parametrize("epoch", LATER)
@pytest.mark.parametrize(("lang", "loader"), [("en", load_en_vocab), ("hi-en", load_hien_vocab)])
def test_later_sets_pass_schedule_validators(lang: str, loader, epoch: int) -> None:
    assert validate_schedule(lang, loader(), load_schedule(lang, schedule_path(lang, epoch)))


@pytest.mark.parametrize("epoch", LATER)
@pytest.mark.parametrize("lang", LANGS)
def test_later_sets_spoiler_gate(lang: str, epoch: int) -> None:
    sched = load_schedule(lang, schedule_path(lang, epoch))
    clues = load_clues(lang, clues_path(lang, epoch))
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
    while d < END:
        secret = secret_for_date(d, lang)
        for i, group in enumerate(_SAME_CONCEPT[lang]):
            if secret in group:
                if i in last and (d - last[i][0]).days < 365 and d >= EPOCH2_START:
                    repeats.append(f"{d} {secret} repeats {last[i][1]} ({last[i][0]})")
                last[i] = (d, secret)
        d += timedelta(days=1)
    assert not repeats, "\n".join(repeats)
