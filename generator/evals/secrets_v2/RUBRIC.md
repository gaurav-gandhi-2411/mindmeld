# Rating rubric for Warmer secret pairs (v2)

Warmer is a daily semantic word-guessing game. Players guess words, and each guess is ranked by meaning-similarity to a hidden SECRET word. There are two editions:
- English: the secret is an English word.
- Hinglish: the secret is a romanized Hindi word, or an English loanword that Hindi speakers use as-is.

On any given day, the two secrets name the same everyday concept for that edition's player. They are culturally tuned for an Indian player, not literal dictionary translations: the Hinglish side may be the word an Indian player naturally associates with the concept (a common local counterpart, or the everyday word for its most familiar form), as long as both sides point at the same thing in everyday life. A pair is written `english / hinglish`.

Judge each pair on four criteria, each true or false:

- **valid_word**: both words are real, correctly spelled everyday words in their language (the Hinglish side in common romanization), and both sides point at the same everyday concept for their player. False if the two sides name different things (for example, two unrelated objects, or a word and a different word from the same theme), or if either word is misspelled or not in everyday use.
- **fair_difficulty**: a typical player could reasonably reach the word by meaning-based guessing within a few dozen guesses. False if the word is too obscure, too abstract, too technical or too niche.
- **unambiguous**: in each language, meaning-based guessing converges on the word: it has one dominant everyday meaning, or its other everyday meanings are closely related to it. False if a second, unrelated everyday meaning is about as common (so the similarity ranking would pull guesses two different ways).
- **inoffensive**: family-friendly in both languages. Nothing violent, sexual, drug-related, hateful, or a slur, and nothing politically or religiously divisive. Ordinary everyday places, objects and festivities are fine; a word is not divisive merely because it belongs to a religious or cultural setting.

A pair is ACCEPTED only if all four are true.
