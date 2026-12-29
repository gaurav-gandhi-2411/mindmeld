# Compact puzzle file format (not built)

**Status:** deferred by GG on 2026-12-29. This records the sizes and the design so it can be picked up later.

Today each puzzle is a gzipped JSON file with one entry per guessable word. The words are stored as
random-looking hashes, written out as text, and that text is what makes the files big.

## Measured sizes

One typical file of each kind, from mindmeld-payloads `192f7b0`, measured on 2026-12-29:

| File | Today | JSON sorted by rank | Compact format |
|---|---|---|---|
| English day, `en/2027-01-05` | 770,886 bytes | 657,982 (-15%) | 335,503 (-56%) |
| Hinglish day, `hi-en/2027-01-05` | 404,016 bytes | 362,322 (-10%) | 203,093 (-50%) |

Sorting by rank needs no app change and ships with the next rebuild. The compact format was measured
by packing the real content with zlib; no reader or writer exists in the repo.

On a 1.6 Mbps link, going from sorted JSON to compact saves about 1.6 s per English puzzle and 0.8 s
per Hinglish puzzle (arithmetic, not measured).

## Design

One zlib-compressed file, in this order:

| Part | Content | English day | Hinglish day |
|---|---|---|---|
| Header | Length, then JSON with every field except `words` and `alt`, plus the row counts | 468 bytes | 456 bytes |
| Words | 6 raw bytes of hash per word, in rank order | 326,566 bytes | 118,336 bytes |
| Similarity | Difference from the previous word, 2 bytes each | 8,009 bytes | 6,095 bytes |
| Other spellings (`alt`) | 6 bytes of hash + 3 bytes of rank | 8 bytes (empty) | 76,726 bytes |

Details that are easy to get wrong:

- **Rank is not simply the row number.** On daily files the singular and plural of the answer both
  hold rank 1, so the ranks have a tie. The header must list the ties.
- **`alt` needs no similarity.** In the four files checked it always equals that of the word with
  the same rank.
- **Similarity must stay** for now. The app never shows it, but it saves it with every guess.
- **Lookups** need a hash index built after download, or a second sorted copy in memory.

A later step could cut hashes to 4 bytes, about a third off the word table. The generator would have
to reject any file where two words collide, and a mistyped word would be accepted by accident about
once in 80,000 tries.

## Rollout

1. Ship an app that tries the new file first and falls back to the JSON file.
2. Publish both formats. The validator must check that they decode to the same content.
3. Stop publishing JSON for new days only when no old app version is in use. The web app updates
   itself; an installed Android or iOS app would not.

Work: a writer and a decoder check in the generator, a reader in the app, a validator rule, and a
shared test file read by both languages. Also covered by the rebuild: bundled onboarding puzzles.

## When to pick this up

When puzzle downloads become a large share of the wait. Today the Flutter engine and app are 2.3 MB
of a first visit's 4.4 MB. For returning players, whose engine is already cached, the puzzle file is
almost the whole download, so they would gain most.
