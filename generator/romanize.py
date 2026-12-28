from __future__ import annotations

"""
Devanagari -> everyday Hinglish spelling, by rule ("सूरज" -> "sooraj", "पेड़" -> "ped").

Used to turn a frequency-ranked Hindi word list into words players type. It aims for the common
casual spelling, not a scholarly transliteration. Other spellings of the same word are matched by
folding (normalize.py), so choosing "aa" or "a" here only affects how a hint looks.
"""

_CONSONANTS = {
    "क": "k", "ख": "kh", "ग": "g", "घ": "gh", "ङ": "n",
    "च": "ch", "छ": "chh", "ज": "j", "झ": "jh", "ञ": "n",
    "ट": "t", "ठ": "th", "ड": "d", "ढ": "dh", "ण": "n",
    "त": "t", "थ": "th", "द": "d", "ध": "dh", "न": "n",
    "प": "p", "फ": "ph", "ब": "b", "भ": "bh", "म": "m",
    "य": "y", "र": "r", "ल": "l", "ळ": "l", "व": "v",
    "श": "sh", "ष": "sh", "स": "s", "ह": "h",
}  # fmt: skip
_NUKTA = {"क": "q", "ख": "kh", "ग": "g", "ज": "z", "ड": "d", "ढ": "dh", "फ": "f", "य": "y"}
_VOWELS = {
    "अ": "a", "आ": "aa", "इ": "i", "ई": "ee", "उ": "u", "ऊ": "oo", "ऋ": "ri",
    "ए": "e", "ऐ": "ai", "ओ": "o", "औ": "au", "ऑ": "o", "ऍ": "e",
}  # fmt: skip
_MATRAS = {
    "ा": "aa", "ि": "i", "ी": "ee", "ु": "u", "ू": "oo", "ृ": "ri",
    "े": "e", "ै": "ai", "ो": "o", "ौ": "au", "ॉ": "o", "ॅ": "e",
}  # fmt: skip
_PRECOMPOSED = {"क़": "क़", "ख़": "ख़", "ग़": "ग़", "ज़": "ज़", "ड़": "ड़", "ढ़": "ढ़", "फ़": "फ़", "य़": "य़"}
_VIRAMA, _NUKTA_SIGN = "्", "़"
_NASALS = {"ं", "ँ"}
_SCHWA = "@"  # inherent vowel, kept or dropped in a second pass

# Spellings the rules cannot reach because everyday usage departs from pronunciation.
_WHOLE_WORD = {"में": "mein", "मैं": "main", "हैं": "hain", "है": "hai", "यह": "yeh", "वह": "woh"}


def _syllables(word: str) -> list[list[str]] | None:
    """Split into [onset, vowel, coda-nasal] units; None when a character is not Hindi."""
    for composed, parts in _PRECOMPOSED.items():
        word = word.replace(composed, parts)
    units: list[list[str]] = []
    i = 0
    while i < len(word):
        c = word[i]
        if c in _CONSONANTS:
            sound = _CONSONANTS[c]
            if word[i + 1 : i + 2] == _NUKTA_SIGN:
                sound = _NUKTA.get(c, sound)
                i += 1
            following = word[i + 1 : i + 2]
            if following == _VIRAMA:
                units.append([sound, "", ""])
                i += 1
            elif following in _MATRAS:
                units.append([sound, _MATRAS[following], ""])
                i += 1
            else:
                units.append([sound, _SCHWA, ""])
        elif c in _VOWELS:
            units.append(["", _VOWELS[c], ""])
        elif c in _NASALS and units:
            units[-1][2] = "n"
        elif c == "ः" and units:
            units[-1][2] = "h"
        else:
            return None
        i += 1
    return units


def romanize(word: str) -> str | None:
    """Return the everyday spelling of one Devanagari word, or None if it is not plain Hindi."""
    if word in _WHOLE_WORD:
        return _WHOLE_WORD[word]
    units = _syllables(word)
    if not units:
        return None
    # Final inherent vowel is silent, except after a cluster ending in a glide ("मित्र" -> "mitra").
    last = units[-1]
    after_cluster = len(units) > 1 and units[-2][1] == ""
    if last[1] == _SCHWA and not last[2] and len(units) > 1:
        last[1] = "a" if after_cluster and last[0] in {"r", "y", "v", "n", "m"} else ""
    # Inner inherent vowels drop between VC_CV, working right to left ("कमरा" -> "kamra").
    for k in range(len(units) - 2, 0, -1):
        onset, vowel, coda = units[k]
        if vowel != _SCHWA or coda or not onset:
            continue
        before, after = units[k - 1], units[k + 1]
        if before[1] and not before[2] and after[0] and after[1]:
            units[k][1] = ""
    out: list[str] = []
    for k, (onset, vowel, coda) in enumerate(units):
        v = "a" if vowel == _SCHWA else vowel
        final = k == len(units) - 1
        # A word-final long vowel is written short: "paani", "ladka", "aaloo" keeps "oo" -> "u".
        if final and len(units) > 1 and not coda:
            v = {"aa": "a", "ee": "i", "oo": "u"}.get(v, v)
        out.append(onset + v)
        if coda:
            labial = k + 1 < len(units) and units[k + 1][0][:1] in {"p", "b", "m"}
            out.append("m" if coda == "n" and labial else coda)
    text = "".join(out)
    # Doubled aspirates are written once: "अच्छा" -> "achha", "पत्थर" -> "patthar" stays.
    return text.replace("chchh", "chh")
