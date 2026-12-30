# English names of the Hinglish answers: how the list was checked

2026-12-30. The list is `generator/vocab/answer-english-names-hi-en.tsv`. When a Hinglish player types
one of these words, the app says "say it in Hindi" and takes no guess.

## Method
- Claude wrote 510 candidate names for 323 Hindi answers (days, packs and the drafted third set). Answers that
  are English loanwords, such as fridge, were left out.
- 310 deliberately wrong pairs were mixed in (jheel = river) and everything was shuffled.
- Two models judged all 820 pairs blind, not told which were which or how many were wrong: Claude
  Sonnet, and `gemma2:9b` run locally. Each also said whether any of the 504 distinct English words is
  the ordinary spelling of a Hindi word.
- No person has reviewed the list. The author and one judge are both Claude models.

## Result
| | Claude | gemma2 | They agree |
|---|---|---|---|
| Candidate names accepted | 500 of 510 | 493 of 510 | 487 of 510 |
| Wrong pairs accepted | 0 of 310 | 78 of 310 | 232 of 310 |
| Words flagged as also Hindi | 22 of 504 | 24 of 504 | 480 of 504 (11 flagged by both) |

gemma2 gave no clear answer for one word, wall. It is counted as not flagged; Claude did not flag it either.

gemma2 is a lenient judge: it accepted a quarter of the wrong pairs. Its approval is weak evidence on its
own, so a name was kept only when both accepted it.

## Dropped: 69 names
- 43 may also be a Hindi word (door, man, sun), according to our own word lists or either judge.
- 25 were refused as an exact name by at least one judge.
- 1 is on the blocklist.

Some drops are clearly over-careful: gemma2 refused battakh = duck, and flagged cow as Hindi. The cost
is small: those words simply get a rank or "Not in word list", as they do today.

**Kept: 441 names for 295 answers.** 28 answers have no name left, 12 of them in the current schedule.

- `judgements.tsv`: every pair with both answers.
- `also-hindi.tsv`: whether each judge called a word an ordinary Hindi word too.
- `dropped.tsv`: every dropped name with the reason.
