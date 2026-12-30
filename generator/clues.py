from __future__ import annotations

"""Clue loading for Phase 5 — keyed line-by-line to the secret schedule."""

from datetime import date
from functools import lru_cache
from pathlib import Path

from config import SECRETS_V2_SUFFIX, START_DATE, VOCAB_DIR


def load_clues(lang: str, path: Path | None = None) -> list[str]:
    """Load and return the clue list for lang from vocab/clues-{lang}.txt.

    Lines starting with # and blank lines are skipped.
    """
    fp = path or (VOCAB_DIR / f"clues-{lang}.txt")
    clues: list[str] = []
    for line in fp.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped and not stripped.startswith("#"):
            clues.append(stripped)
    return clues


def v2_clues_path(lang: str) -> Path:
    """Epoch-2 clue file, keyed line-by-line to secrets_{lang}_v2.txt."""
    return VOCAB_DIR / f"clues-{lang}{SECRETS_V2_SUFFIX.replace('_', '-')}.txt"


@lru_cache(maxsize=8)
def _cached_clues(lang: str, epoch: int) -> tuple[str, ...]:
    return tuple(load_clues(lang, v2_clues_path(lang) if epoch == 2 else None))


def clue_for_date(puzzle_date: date, lang: str, clues: list[str] | None = None) -> str:
    """Return the clue for puzzle_date in lang.

    Uses the same modular arithmetic as secret_for_date so clue[i] always
    pairs with schedule[i]. Same epoch rule too: an explicit `clues` list is indexed
    from START_DATE as before; `clues=None` picks epoch 1 or epoch 2 by date (see
    schedule.secret_for_date and config.EPOCH2_START).
    """
    if clues is None:
        from schedule import epoch_for_date  # local import: schedule imports profanity, not clues

        epoch, epoch_start = epoch_for_date(puzzle_date)
        cached = _cached_clues(lang, epoch)
        if not cached:
            raise ValueError(f"Empty clue list for lang={lang!r} (epoch {epoch})")
        return cached[(puzzle_date - epoch_start).days % len(cached)]
    if not clues:
        raise ValueError(f"Empty clue list for lang={lang!r}")
    delta = (puzzle_date - START_DATE).days
    return clues[delta % len(clues)]
