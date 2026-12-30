# English names of the Hinglish answers: how the list was checked

2026-12-31. The list is `generator/vocab/answer-english-names-hi-en.tsv`. When a Hinglish player types
one of these words, the app says "say it in Hindi" and takes no guess.

## Method
- Claude wrote 510 candidate names for 323 Hindi answers (days, packs and the drafted third set). Answers that
  are English loanwords, such as fridge, were left out.
- 310 deliberately wrong pairs were mixed in (jheel = river) and everything was shuffled.
- Three models judged all 820 pairs blind, not told which were which or how many were wrong: Claude
  Sonnet, and `gemma2:9b` and `llama3.1:8b` run locally.
- **A name stays if at least two of the three accept it** and it is not also a Hindi word. Claude and gemma2
  each said whether any of the 504 distinct English words is the ordinary spelling of a Hindi word.
- No person has judged the pairs. The author and one judge are both Claude models. The project owner
  removed two names: mann = heart and sharbat = squash.

## Result
| | Claude | gemma2 | llama3.1 | Two of three | All three agree |
|---|---|---|---|---|---|
| Candidate names accepted | 500 of 510 | 493 of 510 | 402 of 510 | 501 of 510 | 388 of 510 |
| Wrong pairs accepted | 0 of 310 | 78 of 310 | 25 of 310 | 10 of 310 | 217 of 310 |

Claude and gemma2 agreed on the Hindi-word question for 480 of 504 words: Claude flagged 22, gemma2 24,
both 11.

**How llama3.1 was asked matters.** With the question the other two got, it said yes to 510 of 510 names
and 309 of 310 wrong pairs, so that run says nothing and was thrown away. Two other forms were tried on 80
pairs. The one used here asks what the Hindi word means first, then whether the English word is one of those
meanings. On the 740 pairs not used to choose it, it accepted 371 of 470 names and 22 of 270 wrong pairs.

llama3.1 is too strict rather than too lenient: it refused roti = bread and mor = peacock. The two-of-three
rule absorbs that.

## What changed from the first list (2026-12-30, both judges had to agree)
- **441 names → 451, for 295 answers → 300.** 12 added, 2 removed.
- Added after gemma2 alone had refused them: duck, nest, fox, ball, pudding, desk, bedding.
- Added after Claude alone had refused them: skirt, shirt, dessert, mutton, tyre. Some are loose, such as
  lehnga = skirt. The cost is small: the player is told to say it in Hindi, and loses no guess.

## Dropped: 59 names
- 47 may also be a Hindi word (door, man, sun), according to our own word lists or a judge.
- 9 were refused by two or more judges.
- 2 were removed by the owner, and 1 is on the blocklist.

23 answers have no name left, 11 of them in the current schedule. Those words simply get a rank or
"Not in word list".

- `judgements.tsv`: every pair with all three answers.
- `also-hindi.tsv`: whether each judge called a word an ordinary Hindi word too.
- `dropped.tsv`: every dropped name with the reason.
