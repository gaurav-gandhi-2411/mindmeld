# Making a meaning-based word game work in Hinglish

**DRAFT, NOT PUBLISHED.**

[Warmer](https://playwarmer.vercel.app/) is a daily word game. You guess a hidden word, and each
guess is ranked by how close it is in meaning. An embedding model does the ranking offline, and
the browser only looks words up in a file.

The English edition was simple to build. The Hinglish edition, Hindi typed in Latin letters, was
not. This is what failed, what I changed, and what is still weak.

A note on who did what. I built this with Claude Code. Claude agents wrote most of the code, the
word lists and the clues, and language models did the judging described below. No person reviewed
those lists or judgments unless I say so. No person has played the game for measurement.

## The first model ranked by spelling, not meaning

I started with a popular multilingual model, `paraphrase-multilingual-MiniLM-L12-v2`. On my
Hinglish test set its rank correlation with the expected ordering was -0.003. Given an English
translation of the hidden word, it put that translation in the two hottest bands 5.1% of the time.

The model had learned Hindi in Devanagari. Latin-script Hindi looked to it like other
Latin-script languages, so words clustered by surface form. A test on 15 failing pairs made this
plain. The mean cosine similarity between a Devanagari word and its English translation was 0.869.
For the same word typed in Latin letters it was 0.344.

I compared nine alternatives. The best was an off-the-shelf model from L3Cube,
`indic-sentence-bert-nli`, which reached 0.639 on the same set. The next section uses
a different, held-out set.

## Fine-tuning failed twice, then worked

My first fine-tune made things worse on held-out secrets. So did the second, which had more data.
On the held-out set the base model scored 0.435, the first attempt 0.376 and the second 0.324.

The data was not the main fault. The method was. Updating every weight of a large model on about a
thousand pairs let it drift in any direction. Switching to LoRA, which trains only 0.12% of the
parameters, and adding hard negatives (words that look close to the model but are not) fixed it.

| Held-out test | Base | Fine-tuned | Difference, 95% interval |
|---|---|---|---|
| Rank correlation, 73 scenarios from 8 secrets | 0.435 | 0.704 | +0.130 to +0.412 |
| English translation lands hot, 16 pairs | 37.5% | 81.3% | +18.8 to +68.8 points |

Intervals come from a paired bootstrap. The secrets were never used in training. A model wrote the
near and middle words of each scenario and the far words were drawn at random. People have not labelled them independently.

The numbers need a warning. I picked the shipped setup from 19 logged runs by looking at these
test scores. The development set I had meant to use was close to useless for that: across eight
configurations its correlation with the test score was 0.12. So the test set did the selecting,
and 0.704 is probably higher than what a fresh set would give. The sample is also small. The
[model](https://huggingface.co/gauravgandhi2411/hinglish-relatedness-sbert) is public.

## The answer is now ranked by its English meaning

Even after fine-tuning, the model still read romanized Hindi partly by its letters. A hidden word
could pull in unrelated words that merely looked similar.

So the Hinglish edition no longer compares guesses with the hidden Hindi word. It compares them
with that word's English meaning, which Claude listed for every answer. Only the
answer itself can show 100%. Frequent Hindi words are also embedded from their Devanagari form.

I compared this on 169 days before switching:

| | Ranked by the Hinglish word | Ranked by the English meaning |
|---|---|---|
| Days with a look-alike in the top 10 | 77 | 22 |
| Claude's blind relatedness score, 0 to 2, 40 days | 0.97 | 1.60 |
| Gemma's blind relatedness score, 0 to 2, 40 days | 1.14 | 1.56 |

Claude also wrote the English meanings, so its own score counts for less. Gemma had no part in them.

## Spelling

Hinglish has no official spelling. The word for "very" is typed "bahut" or "bohot".
The game has to treat those as one word without treating two different words as one.

When I measured it on 267 spelling variants collected from real transliteration data, the two
spellings landed in the same heat band only 67.4% of the time (95% interval 53.8% to 80.1%).
I tried retraining with spelling variants. It scored 66.3% and broke other things, so I dropped it.

Spelling turned out to be a lookup problem, not a model problem. The game now tries, in order: the
exact word, a listed alternative, then folded forms. Folding collapses common habits such as
doubled vowels, z for j, w for v, and a dropped "h".

Folding has a cost. The looser it is, the more often two unrelated words collide. An independent
checking agent found that unrelated English words could win 27 Hinglish days, because their folded
spelling matched the answer. I gave 69 such words their own entry and rank.

The collisions also ran the other way. Many common Hindi words are spelled like English ones:
"main" means I, and "log" means people. Of the 2,000 most common Hindi words, 176 had some
spelling that led to an English word. 75 of those needed a change. A test now guards the rule.

## Vocabulary: from about 10,500 words to 19,700

Players typed ordinary words and were told they did not exist. The cause was plain. The Hindi list
was a short starter list of a few hundred words.

I added frequent Hindi words from a frequency list, romanized by rule, and a second list of
everyday words. The Hinglish list per day went from about 10,500 to about 19,700.

To measure this without grading my own homework, a separate Claude agent wrote two lists without
seeing the vocabulary. I score them as totals only and never look at the misses, so that they stay
unused evidence.

| Held-out list | Before | Now |
|---|---|---|
| Everyday words accepted | 187 of 350 | 349 of 350 |
| Spelling variants accepted | 54 of 150 | 139 of 150 |
| Variants with the same rank as the standard spelling | 49 of 150 | 125 of 150 |

Same puzzle date, old file and current file. Two cautions. Nine of the 349 accepted words match
only as English words of the same spelling. And accepted does not mean sensibly ranked.

The price is size: a Hinglish puzzle file grew from about 150 KB to about 360 to 400 KB.

## Safety

A frequency list from the real world contains things a game must not suggest.

Claude and a local `gemma2:9b` screened the added words blind, and `llama3.1:8b` looked at the
words where they disagreed. A word flagged by two was removed. The screen was checked with planted
bad words: Claude caught 53 of 53, the local screen 46 of 53. For words flagged only once, a first
setup asked about 40 words per question and flagged 32% of harmless control words, so I changed it
to one word per question.

Removing was too blunt. It took out ordinary words with a second sense. So the rule became:

- Slurs and sexual terms are blocked.
- A removed word whose English meaning is on the English block list (murder, suicide, drugs) did not
  come back.
- A word whose main meaning is an ordinary animal or object is allowed, even if people also use it
  as an insult.
- Ordinary words that the screen had doubts about can be guessed, but are never shown as hints.
- Words for who people are (religion, nationality, sexual orientation, gender) can be guessed, and
  are never a hint or an answer.

Of 311 words the first vote removed, 209 came back for guessing and 102 stayed out.

## "Right idea, now say it in Hindi"

A Hinglish player often types the English name of the thing. That does not win, and a rank of 2
with no explanation feels like a bug. The game now answers: say it in Hindi. No guess is used.

That needs a list of exact English names per answer. Claude proposed 510. I mixed in 310 wrong
pairs on purpose and asked three models to judge all 820 blind.

| Judge | Real names accepted, of 510 | Wrong pairs accepted, of 310 |
|---|---|---|
| Claude Sonnet | 500 | 0 |
| `gemma2:9b` | 493 | 78 |
| `llama3.1:8b` | 402 | 25 |
| At least two of the three | 501 | 10 |

The third judge is the lesson. Asked the same question as the others, `llama3.1` said yes to 510
of 510 names and 309 of 310 wrong pairs. That is not a judge. I threw the run away. Without the
planted wrong pairs I would have read it as strong agreement. I then asked it differently, first
what the Hindi word means and then whether the English word is one of those meanings.

A name stays if two judges accept it and it is not also a Hindi word. The list has 451 names for
300 answers. The wording of the question for the third judge was chosen on 80 of the pairs, and
one of the judges and the author of the list are both Claude models.

## Blocked words in my own tutorials

The daily files and packs were checked against the block list. The two tutorials shipped inside
the app were not. They had been built before the current lists and never rebuilt.

So the first thing a new player saw ran on an old vocabulary. Its known words included 592 blocked
ones in English and 128 in Hinglish, and one sat among the English hints. The checks in the
puzzle repository caught it the first time those files went there. The first rebuild then offered
a hint that contained the answer. Both are fixed, and a test now covers the tutorials
([PR #143](https://github.com/gaurav-gandhi-2411/mindmeld/pull/143)).

The lesson is to list what a check covers, not what its name suggests.

## What is still weak

**The clues and words are not proven in Hinglish.** I had two local models play a drafted set of
180 days. English met my target of 75% solved within 15 guesses. Hinglish did not: the two models
solved 58% and 35% of plays. Telling them to guess only in Hindi did not measurably help. These
models are weak at Hinglish, so I cannot tell a hard clue from a weak player
([difficulty report](../difficulty-report.md)).

**Some words still rank oddly.** A few short Hindi words are split by the tokenizer into pieces
that match English words. One round of extra hard negatives did not fix it
([known limitations](../known-limitations.md)).

**Nothing here has been checked by people at scale.** The planned next step is a private test with
20 to 50 players. Their completion rates will say more than any of the tables above.

## What I would do again

- Hold some data out before fixing anything, and do not look at the misses.
- Plant wrong answers in every model-judged task.
- Keep a second set for choosing between runs. I did not have a useful one, and my headline number
  is weaker for it.
- Ask of each check which files it actually reads.
