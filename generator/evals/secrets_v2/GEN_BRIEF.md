# Warmer secret-pair generation brief (shared by both model families)

Warmer is a daily semantic word-guessing game, similar in kind to "guess the hidden word by meaning". Every day has one hidden SECRET word per edition:
- **English edition**: an English word.
- **Hinglish edition**: a romanized Hindi word (Hinglish), or an English loanword that Hindi speakers use as-is.

The two editions are translation-paired: on a given day, both secrets are the same concept.

## Format of a pair
`english_word<TAB>hinglish_word`, for example `rain	baarish`, `village	gaon`, `doctor	doctor`.

## Rules for a candidate pair
1. **Same concept.** The Hinglish word is the everyday Hindi word for the English word's meaning, romanized the common way.
2. **The Hinglish word must come from the allowed Hinglish vocabulary list** (hinglish_pairs.tsv: `word<TAB>english_anchor`). The only exception is an English loanword that Hindi speakers commonly say as-is (school, doctor, train). In that case both sides are the same English word. Keep loanword pairs to roughly 1 in 8, matching the existing list (9 of 68).
3. **The English word is a common, guessable, concrete or familiar everyday noun or concept**, single word, lowercase, letters only, 3-15 characters. No proper nouns, brands or plurals unless the plural is the normal form.
4. **Family-friendly**: no violence, gore, sex, drugs, religion-as-controversy, politics, slurs, illness-as-shock, death-focused words.
5. **Difficulty**: similar to the existing list. Fair to guess within ~20-60 guesses by meaning, so not too abstract and not too niche.
6. **Unambiguous**: the word should have one clearly dominant everyday meaning.
7. **Do NOT use any word already in the existing schedule** (existing.json: `en` and `hi` lists, 68 pairs).
8. **No two candidates share an English word or a Hinglish word.**

## Existing list style (for reference; do not reuse)
ocean/samunder, music/gaana, rain/baarish, family/parivar, mountain/pahad, fire/aag, dream/sapna, money/paisa, school/school, friend/dost, kitchen/rasoi, garden/bagicha, bridge/pul, village/gaon, temple/mandir, journey/safar, shadow/parchhain, river/nadi, memory/yaad, festival/tyohar, mirror/aaina, blanket/razaai, butterfly/titli, courage/himmat, lamp/diya, treasure/khazana, wisdom/gyaan, childhood/bachpan, wedding/shaadi, window/khidki, perfume/khushbu, moon/chaand, clock/ghadi, flower/phool, kite/patang, watermelon/tarbooz, coconut/nariyal, chili/mirch, waterfall/jharna, milk/dudh.

## Rating rubric (used later, separately)
A pair is ACCEPTED only if all four hold:
- **valid_word**: both are real, correctly spelled, everyday words in their language, and the pair is a correct translation.
- **fair_difficulty**: a typical player could reasonably reach it by meaning-based guessing. Not too obscure, abstract or niche.
- **unambiguous**: one clearly dominant everyday meaning in each language.
- **inoffensive**: family-friendly in both languages.
