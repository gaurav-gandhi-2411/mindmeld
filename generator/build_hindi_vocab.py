from __future__ import annotations

"""
Build vocab/hindi_frequency.tsv: everyday and frequent Hindi words, in Hinglish spelling.

    python build_hindi_vocab.py

Sources: vocab/hindi_everyday.tsv (by topic, with typed spellings), then wordfreq's Hindi list, top
HINDI_TOP_N by frequency. Output rows are word<TAB>devanagari, in that order. The model embeds the
Devanagari; players see and type the Hinglish form. The file is committed so that builds do not
depend on the wordfreq version.

Left out:
  - anything not plain Hindi script, or one letter long;
  - blocked words: by folded spelling, and by Devanagari (blocklist_devanagari_stems.txt), because
    a generated spelling can differ from every spelling on the Hinglish blocklists;
  - words the curated list or a more frequent row already has, in any spelling;
  - spellings that are also common English words: those keep their existing English entry, unless
    hi-en-both-languages.txt says the Hindi word wins (hum, main, log).
"""

import re
import unicodedata

from config import VOCAB_DIR
from normalize import load_alias_map, normalize
from profanity import load_en_profanity, load_hi_profanity
from romanize import romanize
from vocab import (
    HINDI_FREQUENCY_FILE,
    _filter_en_for_hien,
    load_alias_spellings,
    load_both_languages,
    load_lookalikes,
    parse_hinglish_file,
)

HINDI_TOP_N = 10_000

# Spellings that differ only in these ways are the same word (zindagi / jindagi, accha / achha,
# shehar / shahar). Narrower than loose_fold: vowel length and "h" after a consonant can separate
# real words (kam / kaam, bai / bhai), so those stay apart.
_SAME_WORD_RULES: list[tuple[re.Pattern[str], str]] = [
    (re.compile(r"chh"), "ch"),
    (re.compile(r"c*(?:ch)+"), "ch"),
    (re.compile(r"ph"), "f"),
    (re.compile(r"z"), "j"),
    (re.compile(r"w"), "v"),
    (re.compile(r"q"), "k"),
    (re.compile(r"[eo]h"), "ah"),
]
_FINAL_NASAL_SIGNS = ("\u0902", "\u0901")  # anusvara, chandrabindu: often not typed (nahin / nahi)


def same_word_key(word: str, devanagari: str = "") -> str:
    """Key shared by different spellings of one word."""
    if devanagari.endswith(_FINAL_NASAL_SIGNS):
        word = word.removesuffix("n")
    for pattern, replacement in _SAME_WORD_RULES:
        word = pattern.sub(replacement, word)
    return word


def without_nukta(devanagari: str) -> str:
    """Drop the nukta dot, which writers often omit: ज़हर and जहर are one word."""
    return unicodedata.normalize("NFD", devanagari).replace("\u093c", "")


def load_blocked_devanagari() -> tuple[frozenset[str], tuple[str, ...]]:
    """Return (exact words, prefixes) from the Devanagari blocklist, without nukta dots."""
    path = VOCAB_DIR / "blocklist_devanagari_stems.txt"
    lines = [s.strip() for s in path.read_text(encoding="utf-8").splitlines()]
    entries = [s for s in lines if s and not s.startswith("#")]
    exact = frozenset(without_nukta(s[1:]) for s in entries if s.startswith("="))
    return exact, tuple(without_nukta(s) for s in entries if not s.startswith("="))


def load_everyday() -> list[tuple[str, str]]:
    """Return the (hinglish, devanagari) rows of vocab/hindi_everyday.tsv."""
    lines = (VOCAB_DIR / "hindi_everyday.tsv").read_text(encoding="utf-8").splitlines()
    rows = [line.split("\t") for line in lines if line and not line.startswith("#")]
    return [(word, deva) for word, deva in rows]


def build_rows(
    source: list[str], everyday: list[tuple[str, str]] | None = None
) -> list[tuple[str, str]]:
    """Merge everyday rows and frequency-ordered Devanagari words into unique rows."""
    candidates = [*(everyday or []), *((romanize(deva), deva) for deva in source)]
    blocked = load_en_profanity() | load_hi_profanity()
    blocked_folds = {normalize(b) for b in blocked}
    blocked_words, blocked_prefixes = load_blocked_devanagari()
    # Hindi has several spellings for one nasal sound (तंबाकू / तम्बाकू). Players see one: tambaaku.
    blocked_spellings = {romanize(b) for b in blocked_words}
    curated = [w for w, _ in parse_hinglish_file()]
    # A frequency word that folds onto a listed word is that word respelled (chaaval / chawal).
    listed = curated + [w for w, _ in everyday or []]
    # Only when a consonant habit separates them: equal folds may be two words (tak / taak).
    listed_folds = {normalize(w) for w in listed}
    listed_keys = {same_word_key(f) for f in listed_folds}
    # Aliases of a curated word too: they already lead to it (chatni -> chutney).
    aliases = {a for a, word in load_alias_map().items() if word in curated}
    curated_folds = {normalize(w) for w in curated} | aliases
    everyday_devanagari = {d for _, d in everyday or []}
    seen_keys = {same_word_key(w) for w in curated}
    hindi_wins = load_both_languages()
    taken = {*_filter_en_for_hien(load_en_profanity()), *load_lookalikes()} - hindi_wins
    taken |= {*curated, *load_alias_spellings()}
    rows: list[tuple[str, str]] = []
    seen_devanagari: set[str] = set()
    for word, deva in candidates:
        bare = without_nukta(deva)
        if bare in blocked_words or bare.startswith(blocked_prefixes):
            continue
        # Verb endings are written with or without the glide (aaiye: 3 spellings of one word).
        spelled = unicodedata.normalize("NFC", deva).replace("ईये", "इए").replace("इये", "इए")
        if spelled in seen_devanagari:
            continue  # the everyday list already has this word under its usual spelling
        if word is None or len(word) < 2 or word in taken or word in blocked_spellings:
            continue
        fold = normalize(word)
        key = same_word_key(word, deva)
        respelled = fold not in listed_folds and same_word_key(fold, deva) in listed_keys
        if deva not in everyday_devanagari and respelled:
            continue
        if fold in blocked_folds:
            continue
        # Hand-listed as a word of its own: gala (throat) next to gaala (cheek).
        own_word = deva in everyday_devanagari and word in hindi_wins
        if not own_word and (fold in curated_folds or key in seen_keys):
            continue
        taken.add(word)
        seen_keys.add(key)
        seen_devanagari.add(spelled)
        rows.append((word, deva))
    return rows


def main() -> None:
    from wordfreq import top_n_list  # local import so tests need no frequency data

    rows = build_rows(top_n_list("hi", HINDI_TOP_N), load_everyday())
    header = [
        "# Generated by build_hindi_vocab.py. Do not edit by hand.",
        "# word<TAB>devanagari: everyday words, then by frequency.",
    ]
    text = "\n".join(header + [f"{w}\t{d}" for w, d in rows]) + "\n"
    HINDI_FREQUENCY_FILE.write_text(text, encoding="utf-8", newline="\n")
    print(f"{len(rows)} words written to {HINDI_FREQUENCY_FILE.name}")


if __name__ == "__main__":
    main()
