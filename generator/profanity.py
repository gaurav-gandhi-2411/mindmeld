from __future__ import annotations

"""
Offline profanity / slur blocklist loader.

Reads bundled text files (no external API calls, no network dependency).
Returns frozensets for O(1) lookup at build time.
"""

from pathlib import Path

from config import VOCAB_DIR


def _load_blocklist(path: Path) -> frozenset[str]:
    """Parse a blocklist file: skip comment lines and blank lines, lowercase everything."""
    words: list[str] = []
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped and not stripped.startswith("#"):
            words.append(stripped.lower())
    return frozenset(words)


_EN_BLOCKLIST_FILES = (
    "profanity_en.txt",
    "blocklist_ldnoobw_en.txt",  # vendored, CC-BY-4.0 -- see file header
    "blocklist_supplement_en.txt",  # curated hate/abuse terms LDNOOBW misses
    "blocklist_visible.txt",  # screened from what players can see -- see file header
)
_HI_BLOCKLIST_FILES = (
    "profanity_hi.txt",
    "blocklist_ldnoobw_hi.txt",  # vendored, CC-BY-4.0 -- see file header
    "blocklist_supplement_hi.txt",  # curated romanized slurs incl. casteist
)


def load_identity_words() -> frozenset[str]:
    """Return words for who people are: players may guess them; never a hint, never an answer."""
    lines = _load_blocklist(VOCAB_DIR / "identity_words.txt")
    return frozenset(word for line in lines for word in line.split())


def load_en_profanity() -> frozenset[str]:
    """Return the English blocklist: all EN files, minus identity words."""
    blocked = frozenset().union(*(_load_blocklist(VOCAB_DIR / f) for f in _EN_BLOCKLIST_FILES))
    return blocked - load_identity_words()


def load_hi_profanity() -> frozenset[str]:
    """Return the romanized Hindi/Hinglish blocklist: all HI files, minus allowed and
    identity words."""
    blocked = frozenset().union(*(_load_blocklist(VOCAB_DIR / f) for f in _HI_BLOCKLIST_FILES))
    return blocked - _load_blocklist(VOCAB_DIR / "blocklist_allow_hi.txt") - load_identity_words()


def load_hint_blocklist() -> frozenset[str]:
    """Return words that may be guessed but must never be shown as a hint."""
    return _load_blocklist(VOCAB_DIR / "blocklist_hints.txt") | load_identity_words()


def is_profane(word: str, blocklist: frozenset[str]) -> bool:
    """Return True if the word (lowercased) appears in the blocklist."""
    return word.lower() in blocklist
