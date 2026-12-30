# Working in this repo

## Handing pull requests to GG

- Never hand over a stacked PR. Every PR targets `main` and merges on its own, in any order where
  that is possible.
- Right before asking GG to merge, each PR must be up to date with `main`, green on every required
  check for its current head, and shown by GitHub as mergeable with no conflicts. Say which merge
  button to use.
- With more than one PR waiting, simulate the whole merge order against `main` first, with the
  merge method GG will use (`git merge-tree`).
- Never depend on GG picking a particular merge method to avoid a conflict. If the method matters,
  restructure the PRs until it does not.
- After each merge, re-check the PRs still waiting and fix any that fell behind before GG gets to it.

Why: #118 was stacked on #117. #117 was squash-merged, and #118 then conflicted in 13 files
(2026-12-28).
