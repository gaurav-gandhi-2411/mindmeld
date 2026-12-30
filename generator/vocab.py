from __future__ import annotations

"""
Vocabulary loaders for English and Hinglish (hi-en) puzzle modes.

English vocab:
  - Derived from wordfreq.top_n_list("en", 80000)
  - Filters: single whitespace token, alpha-only ASCII, length 3-15, not profane
  - Cached to vocab/en.txt for reproducible builds (re-derive if file absent)

Hinglish vocab:
  - Base: curated hinglish.txt (word<TAB>anchor pairs)
  - Combined with top ~10k filtered English words (code-mixed play; players type both)
  - All embedded with the multilingual model
"""

import re
from functools import lru_cache
from pathlib import Path

from config import EN_MAX_LEN, EN_MIN_LEN, EN_TOP_N, EN_VOCAB_MAX, HIEN_EN_TOP_N, VOCAB_DIR
from profanity import load_en_profanity, load_hi_profanity

_ASCII_ALPHA_RE = re.compile(r"^[a-z]+$")

HINDI_FREQUENCY_FILE = VOCAB_DIR / "hindi_frequency.tsv"


def _is_valid_en_word(word: str, profanity: frozenset[str]) -> bool:
    """
    Return True iff the word passes all English vocab filters.

    Filters are ordered cheapest-first:
    1. Length bound (avoids regex on clearly invalid tokens).
    2. ASCII alpha-only (no digits, hyphens, apostrophes).
    3. Profanity check.
    """
    w = word.lower()
    if not (EN_MIN_LEN <= len(w) <= EN_MAX_LEN):
        return False
    if not _ASCII_ALPHA_RE.match(w):
        return False
    return w not in profanity


def derive_en_vocab() -> list[str]:
    """
    Derive English vocabulary from wordfreq, apply filters, return frequency-ordered list.

    wordfreq.top_n_list returns words roughly in frequency order (most common first).
    We preserve that ordering in the output list — do NOT sort alphabetically,
    because downstream callers may depend on index stability.
    The result is capped at EN_VOCAB_MAX to comply with the spec range of ~40–60k words.
    """
    from wordfreq import top_n_list  # local import so test stubs can avoid it

    profanity = load_en_profanity() | load_hi_profanity()
    raw = top_n_list("en", EN_TOP_N)
    filtered = [w.lower() for w in raw if _is_valid_en_word(w, profanity)]
    # Cap to spec range — wordfreq order is frequency order, so truncation keeps the most common.
    return filtered[:EN_VOCAB_MAX]


def load_en_vocab() -> list[str]:
    """
    Return English vocab list: read from vocab/en.txt if present, else derive and cache.

    The file cache ensures vocab stability across wordfreq version bumps.
    Words in en.txt that fail current filters are silently skipped on reload —
    this lets us tighten filters without re-deriving, at the cost of minor drift.
    """
    cache_path = VOCAB_DIR / "en.txt"
    if cache_path.exists():
        # Union EN+HI (India-first audience), same as hi-en: HI-only entries such as
        # "randi" must not be guessable in EN either.
        profanity = load_en_profanity() | load_hi_profanity()
        words: list[str] = []
        for line in cache_path.read_text(encoding="utf-8").splitlines():
            w = line.strip()
            if w and not w.startswith("#"):
                wl = w.lower()
                if _is_valid_en_word(wl, profanity):
                    words.append(wl)
                    # Cap enforced here too so a stale oversized en.txt can't leak through.
                    if len(words) >= EN_VOCAB_MAX:
                        break
        return words

    # Derive, cache, return
    vocab = derive_en_vocab()
    VOCAB_DIR.mkdir(parents=True, exist_ok=True)
    lines = ["# Auto-generated English vocab — do not edit manually"] + vocab
    cache_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return vocab


# ---------------------------------------------------------------------------
# Hinglish vocab
# ---------------------------------------------------------------------------


def parse_hinglish_file(path: Path | None = None) -> list[tuple[str, str]]:
    """
    Parse hinglish.txt → list of (romanized_word, english_anchor) tuples.

    Lines starting with # are comments. Blank lines are skipped.
    Entries with missing tabs produce a ValueError to catch malformed lines early.
    """
    fp = path or (VOCAB_DIR / "hinglish.txt")
    result: list[tuple[str, str]] = []
    for lineno, raw in enumerate(fp.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "\t" not in line:
            raise ValueError(f"hinglish.txt line {lineno}: missing tab separator: {line!r}")
        word, anchor = line.split("\t", 1)
        result.append((word.strip().lower(), anchor.strip().lower()))
    return result


@lru_cache(maxsize=1)
def load_hindi_frequency() -> dict[str, str]:
    """{hinglish_word: devanagari} for the frequent Hindi words from build_hindi_vocab.py.

    Players can guess these, but hints never show them: the list includes grammar words and
    inflected forms ("ke", "unhonne") that would make poor hints.
    """
    if not HINDI_FREQUENCY_FILE.exists():
        return {}
    lines = HINDI_FREQUENCY_FILE.read_text(encoding="utf-8").splitlines()
    rows = (line.split("\t") for line in lines if line and not line.startswith("#"))
    return {word: devanagari for word, devanagari in rows}


def _filter_en_for_hien(profanity_en: frozenset[str]) -> list[str]:
    """
    Return top HIEN_EN_TOP_N English words suitable for the hi-en vocab.

    Uses the cached en.txt to avoid re-running wordfreq.
    Falls back to deriving inline if en.txt is not yet built.
    """
    cache_path = VOCAB_DIR / "en.txt"
    if cache_path.exists():
        words: list[str] = []
        for line in cache_path.read_text(encoding="utf-8").splitlines():
            w = line.strip()
            if w and not w.startswith("#"):
                wl = w.lower()
                if _is_valid_en_word(wl, profanity_en):
                    words.append(wl)
                    if len(words) >= HIEN_EN_TOP_N:
                        break
        return words

    # en.txt not yet built — derive a small slice inline
    from wordfreq import top_n_list

    raw = top_n_list("en", HIEN_EN_TOP_N * 3)  # over-sample to account for filter losses
    filtered: list[str] = []
    for w in raw:
        wl = w.lower()
        if _is_valid_en_word(wl, profanity_en):
            filtered.append(wl)
            if len(filtered) >= HIEN_EN_TOP_N:
                break
    return filtered


@lru_cache(maxsize=2)
def load_answer_forms(lang: str) -> dict[str, list[str]]:
    """{answer: other forms that also win} from vocab/answer-forms-{lang}.tsv."""
    path = VOCAB_DIR / f"answer-forms-{lang}.tsv"
    if not path.exists():
        return {}
    lines = path.read_text(encoding="utf-8").splitlines()
    rows = (line.split("\t") for line in lines if line and not line.startswith("#"))
    return {answer: forms.split() for answer, forms in rows}


def load_answer_meanings(lang: str, packs: bool = False) -> dict[str, str]:
    """{answer: its English meaning} for daily or pack answers; empty without a file."""
    path = VOCAB_DIR / f"answer-meanings-{'packs-' if packs else ''}{lang}.tsv"
    if not path.exists():
        return {}
    lines = path.read_text(encoding="utf-8").splitlines()
    rows = (line.split("\t") for line in lines if line and not line.startswith("#"))
    return dict(rows)


def load_english_names() -> dict[str, list[str]]:
    """{Hinglish answer: its exact English names}; the app answers these with "say it in Hindi"."""
    lines = (VOCAB_DIR / "answer-english-names-hi-en.tsv").read_text(encoding="utf-8").splitlines()
    rows = (line.split("\t") for line in lines if line and not line.startswith("#"))
    return {answer: names.split() for answer, names in rows}


@lru_cache(maxsize=1)
def load_lookalikes() -> list[str]:
    """Words that share an answer's loose spelling ("tally" for thaali) but mean something else.

    Listed as ordinary guessable words, so they get their own rank instead of winning.
    """
    lines = (VOCAB_DIR / "hi-en-lookalikes.txt").read_text(encoding="utf-8").splitlines()
    return [line.strip() for line in lines if line.strip() and not line.startswith("#")]


def load_both_languages() -> frozenset[str]:
    """Return the English spellings that Hinglish players use for a Hindi word or a loanword."""
    lines = (VOCAB_DIR / "hi-en-both-languages.txt").read_text(encoding="utf-8").splitlines()
    return frozenset(word for line in lines if not line.startswith("#") for word in line.split())


def load_alias_spellings() -> list[str]:
    """Return every alternative spelling in vocab/hi-en-aliases.txt."""
    lines = (VOCAB_DIR / "hi-en-aliases.txt").read_text(encoding="utf-8").splitlines()
    rows = [line.partition(":")[2] for line in lines if not line.startswith("#")]
    return [spelling.strip() for row in rows for spelling in row.split(",") if spelling.strip()]


def load_hien_vocab() -> list[str]:
    """
    Return the combined hi-en vocabulary (deduplicated, profanity-filtered).

    Order: curated Hinglish words, then frequent Hindi words, then English top-N, then lookalikes.
    Deduplication is exact-string (lowercased) — "dost" from hinglish and
    a hypothetical "dost" from English would be merged to one entry.
    """
    profanity_en = load_en_profanity()
    profanity_hi = load_hi_profanity()
    # A listed second spelling is found through the alias map. As its own entry it would get its own
    # rank, so a player typing "thali" for "thaali" would not win.
    excluded = profanity_en | profanity_hi | frozenset(load_alias_spellings())

    hi_pairs = parse_hinglish_file()
    # Deduplicate within Hinglish list (hinglish.txt may have same romanization twice
    # with different anchor meanings; keep first occurrence).
    seen_hi: set[str] = set()
    hi_words: list[str] = []
    for w, _ in hi_pairs:
        if w not in excluded and w not in seen_hi:
            hi_words.append(w)
            seen_hi.add(w)

    en_words = _filter_en_for_hien(profanity_en)

    seen: set[str] = set(hi_words)
    combined = list(hi_words)
    for w in [*load_hindi_frequency(), *en_words, *load_lookalikes()]:
        if w not in seen and w not in excluded:
            combined.append(w)
            seen.add(w)
    return combined


# ---------------------------------------------------------------------------
# Residual-attack production levers (spec-residual-attack.md): L2's targeted
# Devanagari-embedding patch and L5's ranking-time commonsense overrides.
# Both are small, curated, build-time-only data files -- same
# "key: value  # comment" format as hi-en-aliases.txt.
# ---------------------------------------------------------------------------

_DEVANAGARI_PATCH_FILE = VOCAB_DIR / "hi-en-devanagari-patch.txt"
_COMMONSENSE_OVERRIDES_FILE = VOCAB_DIR / "hi-en-commonsense-overrides.txt"


def _parse_kv_file(path: Path) -> dict[str, str]:
    """Parse a 'key: value  # comment' file into {key: value}, both
    lowercased/stripped. Blank lines and full-line comments skipped. Empty
    dict if the file doesn't exist -- these levers are opt-in, never
    required for a build to succeed."""
    result: dict[str, str] = {}
    if not path.exists():
        return result
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if "#" in line:
            line = line[: line.index("#")].strip()
        if ":" not in line:
            continue
        key, value = line.split(":", 1)
        key = key.strip().lower()
        value = value.strip()
        if key and value:
            result[key] = value
    return result


@lru_cache(maxsize=1)
def load_devanagari_patch() -> dict[str, str]:
    """{romanized_word: devanagari_spelling} for lever L2's narrow, confirmed
    subword-collision word list (vocab/hi-en-devanagari-patch.txt)."""
    return _parse_kv_file(_DEVANAGARI_PATCH_FILE)


def apply_devanagari_patch(vocab: list[str]) -> list[str]:
    """
    Return a NEW list positionally aligned to `vocab`, with each patched
    word's TEXT replaced by its Devanagari spelling -- for feeding to
    embed_vocab ONLY. `vocab` itself must stay unchanged so every downstream
    consumer (word_to_idx, secret matching, hints, display) keeps using the
    romanized spelling; only the embedding input differs at patched
    positions. A no-op copy when the patch file is empty/absent.

    Frequent Hindi words (load_hindi_frequency) are all embedded this way. The model never saw
    their romanized form in tuning, and places them better from Devanagari.
    """
    patch = load_hindi_frequency() | load_devanagari_patch()
    return [patch.get(w, w) for w in vocab]


@lru_cache(maxsize=1)
def load_commonsense_overrides() -> dict[str, str]:
    """{secret: related_word} for lever L5's ranking-time knowledge
    overrides (vocab/hi-en-commonsense-overrides.txt) -- see
    payload._build_payload_core for where the override is applied."""
    return _parse_kv_file(_COMMONSENSE_OVERRIDES_FILE)
