from __future__ import annotations

"""
The game as a player meets it, for simulated players: the clue, and for each guess the rank, heat
label and closeness percentage. Reads real payload files and looks words up the way the app does.

Rejected words and repeats cost nothing, as in the app. Hints are not offered.
"""

import gzip
import json
import math
import sys
from dataclasses import dataclass, field
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE.parents[1]))
sys.path.insert(0, str(HERE.parent / "hinglish_coverage"))

from measure import lookup  # noqa: E402

from rival import band_for_rank  # noqa: E402

BANDS = ("win", "Scorching", "Hot", "Warm", "Cold", "Freezing")
# Longer than any real limit, so that different limits can be compared on the same games.
MAX_TURNS = 20


def closeness_percent(rank: int, n: int) -> int:
    """Mirror of closenessPercent in app/lib/core/models.dart."""
    if rank <= 1:
        return 100
    if rank >= n:
        return 0
    return min(99, round(100 * (1 - math.log(rank) / math.log(n))))


def load_payload(root: Path, lang: str, day: str) -> dict:
    return json.loads(gzip.decompress((root / lang / f"{day}.json.gz").read_bytes()))


@dataclass
class Game:
    payload: dict
    guesses: list[tuple[str, int]] = field(default_factory=list)
    rejected: list[str] = field(default_factory=list)

    @property
    def n(self) -> int:
        return self.payload["n"]

    @property
    def won(self) -> bool:
        return bool(self.guesses) and self.guesses[-1][1] == 1

    @property
    def over(self) -> bool:
        return self.won or len(self.guesses) >= MAX_TURNS

    def guess(self, word: str) -> int | None:
        """Play one word. Returns its rank, or None when it is rejected or already tried."""
        word = word.strip().lower()
        hit = lookup(word, self.payload) if word else None
        if hit is None or any(rank == hit[0] for _, rank in self.guesses):
            self.rejected.append(word)
            return None
        self.guesses.append((word, hit[0]))
        return hit[0]

    def line(self, word: str, rank: int) -> str:
        band = BANDS[band_for_rank(rank, self.n)]
        return f"{word}: #{rank} {band} {closeness_percent(rank, self.n)}%"
