# Warmer (mindmeld): Phase C spec, launch readiness (v2)

Owner: GG. Executor: Claude Code (Opus 5.5 orchestrator, executor + verifier subagents, sequential).
Repos: `gaurav-gandhi-2411/mindmeld`, `gaurav-gandhi-2411/mindmeld-payloads` (both public).
Date: 2026-12-26. Replaces the 2026-11-03 version, which was never committed and no longer matches the shipped game (pairs, clues, 180-pair cycle, 12–15 guess limit).
Baseline: audit of 2026-12-26 (mindmeld 6e66037, payloads bf3a5cc).
Zero spend: free tiers only, no paid APIs, never set `ANTHROPIC_API_KEY`.

## 1. State at baseline (verified in the audit)

- Daily puzzle works in both languages; published through 2027-06-15.
- Production is the 2026-08-14 build. Main is 46 commits ahead; the missing-puzzle fallback (#41) is not live.
- No puzzle was published for 2026-12-01 to 12-17. The alert opened 11-17 and nobody saw it; generation is manual.
- First visit downloads about 27.6 MB (3.2 MB page + 25 MB offline cache). Slow-mobile time to playable: about 21 s.
- Hinglish rejects 29 of 121 everyday words and 18 of 30 spelling variants.
- Visible hints and near neighbours include sexual, drug and political terms.
- Feedback labels are wrong (best guess shows "Top 100.0%"; unrelated words show 54–71%).
- Analytics sends nothing. The app offers reminders that cannot be delivered. The privacy policy has placeholders.
- The difficulty harness cannot see the answer, so its solve rates are not evidence of fairness.
- Rebuilding payloads is not byte-reproducible (12 of 69 English files differ by up to 2 ranks).

## 2. Decisions in force

| Decision | Value |
|---|---|
| Deploy main to Vercel now | Approved (2026-11-03) |
| Delete repo secret FIREBASE_SERVICE_ACCOUNT, c4bba's key, then project mindmeld-c4bba | Approved (2026-11-03) |
| Issue #12 closing comment | Text approved 2026-11-03. Re-verify every claim; post only if all still hold, otherwise return to GG |
| Delete intermediate training checkpoints | Approved; keep the best checkpoint per run and the published model's source |
| Hosting | Cloudflare Pages, `playwarmer.pages.dev` primary; vercel.app names 308-redirect, never released |
| Analytics | GoatCounter, six events; remove the Google tag |
| Server-ranked mode and global leaderboard | Deferred until analytics shows about 500 daily players. Friend groups stay |
| Launch | Private test with 20–50 people after W0–W5; public posts only after the gate in §5 |
| Guess limit 12–15 | Keep for the private test; decide from measured completion rates |
| Privacy-policy contact | gauravgandhi429@gmail.com |
| Exposed web key | No rotation (public by design, referrer-locked) |

## 3. Rules

- Past days are immutable. "Unplayed" means date ≥ today (UTC) + 2; only unplayed days may be rebuilt.
- Sequential work, one worktree per repo, removed after merge. Disk growth cap 15 GB per session.
- Never print key material or user data. No local polling loops; use GitHub auto-merge.
- CC merges under its merge gate (verifier pass, required checks green, `--match-head-commit`). If a hook refuses, stop and give GG click-by-click steps.
- Production deploys in W0 and W4 are approved once their acceptance checks pass on a preview. The Cloudflare cutover (redirecting the vercel.app names) needs GG's explicit go.
- Nothing is posted publicly without GG approving the final text.
- Quality judgments by models are labelled as model judgments, never as human review or "consensus" unless agreement supports it.

## 4. Work stages (in order)

### W0. Close-out of approved items
1. Deploy main to Vercel. Check: opening 2026-12-17 in the archive shows a labelled older puzzle, not an error.
2. Merge #99 → payloads #11 → payloads #12 (sensitive pairs). Check: the five dates decode to the new words.
3. Merge #98 (wording) and #47 (blocklist parity).
4. Remove the secret, the key, then the c4bba project, after one last reference check across both repos, Vercel env and the live bundle.
5. Close issue #12 per the decision above.
6. Hide the reminder offer in the app. Fix the privacy policy (contact address; describe only analytics that run).
7. Monitor: assign alert issues to GG so GitHub emails him. Test once.
8. Resolve the two secret-scanning alerts with a reason. Delete merged branches. Correct stale README numbers from CI.
9. Delete approved checkpoints; report GB freed.

### W1. What the player sees
1. Fix feedback: best guess reads "Top 1%" or better; unrelated words near 0%; no "Par" line before a result; no "so close" on a far guess. Tests assert the label text, not only the number.
2. Archive hides days that were never published.
3. An invite link shows the invite before onboarding.
4. Fix the three flaky win-path tests (20 consecutive green runs), then clear the dependency PRs. Report remaining critical and high alerts and whether any reach players.

### W2. Puzzle data, one rebuild
Order matters; the rebuild happens once, at the end.
1. **Reproducibility.** Make generation byte-identical across runs (stable tie-breaking and rounding). Check: two full rebuilds match 100%.
2. **Hinglish vocabulary.** Find why common words are missing (source list, filter, or normaliser), fix at the cause, add spelling rules. Targets: ≥ 98% of the 121-word list accepted; ≥ 80% of the 30 variants accepted and mapped to the standard spelling's rank. Extend both lists to at least 300 words and 100 variants, written before the fix, and report on those too.
3. **Hints and neighbours.** Widen the blocklist (sexual, drugs, slurs, current conflicts) and apply it to visible hints and the top 50 neighbours. Target: 0 flagged terms across all unplayed days. Where spelling beats meaning (e.g. cumin), report the count and propose a fix.
4. **Repeats.** No concept repeats within 365 days (fix 2027-03-03 and 03-21).
5. **Difficulty evidence.** Replace the word-blind harness:
   - Solver A: uses the embedding model, the clue and guess feedback.
   - Solver B: two or three model families playing from the clue and feedback, as players (Claude via CC, plus local models that fit 8 GB VRAM), on a stratified sample of at least 60 days per language, 3 seeds each.
   - Report solve rate within the guess limit with 95% intervals, guesses to win, and agreement between A and B (Spearman).
   - Set par and the guess limit per day from these results. Flag any day whose solve rate is below 60% for both solvers.
   - Label the results as simulated; real completion rates replace them after the private test.
6. **Validate** every published and unplayed file (including 2026-10-31 to 11-30 and dates after 2027-02-25).
7. **Rebuild** all unplayed days once. Checks: validator clean; past days byte-identical; live site loads tomorrow+1 in both languages.

### W3. Speed and size
1. Offline cache holds only the engine variant in use and today's files. Target: first visit under 5 MB.
2. Remove unused scripts (purchases, Google tag); load Firebase only when Friends is opened.
3. Short cache lifetime with revalidation for files without hashed names.
4. Targets on the audit's slow-mobile profile (1.6 Mbps, 4× CPU), three runs: playable under 8 s. If Flutter cannot reach 8 s, report the floor and the options (lighter renderer, or a small HTML page for the daily puzzle) for GG to decide.

### W4. Hosting on Cloudflare Pages
1. App project `playwarmer`, built and deployed from GitHub Actions (Flutter version pinned). Preview per PR; production on main merge, with a smoke test (load, render today's puzzle in both languages, submit one guess) and automatic rollback.
2. Payloads served from Cloudflare as well; GitHub Pages retired only after the app and monitor point at the new origin.
3. Before cutover: add `playwarmer.pages.dev` to the web-key referrer list and Auth authorised domains; verify Friends sign-in from the new origin.
4. Cutover (GG's go): vercel.app names 308-redirect with path preserved. Share text and all links use the pages.dev address.

### W5. Measurement
GoatCounter with six events, each tagged by language: visit, first guess, onboarding finished, daily started, daily finished (win or loss, with guess count), share tapped. No cookies. Check: a scripted session produces all six.

### W6. Never go dark again
1. Daily browser check that loads the site and plays one guess; failure opens an assigned issue.
2. Generation workflow that produces the next puzzle set as a pull request, using the W2 pipeline. First real run prepares the set due before 2027-06-16.
3. Prove the 2027-05-17 reminder creates a real issue (test in a scratch issue, then close it).

## 5. Launch gates

**Private test (20–50 people):** W0–W5 done; 0 open critical player-facing bugs. Success measures, from GoatCounter: share of visitors who make a first guess, share who finish the daily puzzle, completion rate per language, shares per finisher, return on day 2 and day 7.

**Public posts:** private-test fixes shipped; 14 consecutive days with both monitors green on the Cloudflare origin; difficulty report published in the repo with honest labels; GG approves each post's text.

## 6. Deferred

Server-ranked mode and global leaderboard; per-puzzle preview images; reminders (keyless federation, no service-account keys); a lightweight web client (only if W3 misses its target); score forgery in Friends (matters only with public rankings).

## 7. Reporting

Per stage, in full: what was done, evidence (commands, URLs, SHAs, numbers, screenshots), before and after, verification method and verdict, deviations, what remains. Mark each claim verified or believed. End with a PR table, GG actions with click-by-click steps, and a disk report.

## Addendum, 2026-12-30

Ordered by GG as one autonomous run, items 0 to 8 in order. The rules in §3, the hand-off rule in
CLAUDE.md and the deploy exception (production deploys from the owner's machine with
`deploy-warmer.ps1` until W4 is live, each with a preview check and a recorded rollback) still apply.
At most two production deploys in the run: after item 3, and at the end if needed. Nothing is created
at Cloudflare, GoatCounter or any other outside service.

0. **Live check of payloads #28**, reported first.
1. **Loading screen.** Inline HTML/CSS in index.html, no extra requests: logo, one line on how to
   play, a progress indication, same visual identity, replaced cleanly when the game is ready. Works
   in both languages' entry paths, offline, and with reduced motion. Target: first paint under 3 s on
   the slow profile, time to playable not worse. First paint joins the speed check's regression rule.
2. **Analytics, off by default.** GoatCounter client with the site code as a build-time value; empty
   means nothing loads and nothing is sent. Eight events, each tagged by language: visit, first
   guess, onboarding finished, daily started, daily finished (win or loss, guess count), share
   tapped, nudge shown, not in word list. No cookies, typed words or identifiers. Tested against a
   local stand-in. The privacy-page change is a separate PR, not merged until analytics is on.
3. **Private-test polish.** Tutorial nudge; keyboard stays open after a nudge and a second English
   name gives clear feedback; share text (one link, no leaks, link previews); "Send feedback" link;
   page language, pinch zoom, screen-reader path. Then deploy.
4. **Nudge list.** A third model family judges the English names blind; a name stays only if two of
   three accept it. "mann = heart" and "sharbat = squash" are dropped. Affected unplayed days rebuilt.
5. **Cloudflare, ready to switch on (W4)**, without an account: workflow, `_headers`, `_redirects`,
   payload hosting plan, smoke test, rollback, and a cutover checklist for GG.
6. **Search basics.** robots.txt, sitemap.xml, canonical link, a short description in the page
   source. Nothing that reveals answers.
7. **Group limits.** Rule-level limits on group creation and membership per account, with emulator
   tests; existing groups unaffected. GG merges; rules are not deployed in this run.
8. **Write-ups.** `docs/difficulty-report.md`, a README refresh with a source for every number, and
   `docs/drafts/how-warmer-works.md` (draft, not published).

Out of scope: the plain-HTML daily page, the compact file format, #132, any outside account, any
public post.

## Addendum, 2026-12-31 (second run)

The 20-group cap is approved only together with leaving. The rules (#150) go live only after the app
has been live a few days and the privacy sentence is published.

1. **Leave group.** On the group screen, with a confirmation. The player's results in that group and
   the membership are deleted in one transaction, then the quota place and `users/{uid}.groupIds`
   (best effort). Everything on the device stays. The group carries on if its creator leaves (no ownership transfer,
   the "created" count does not go down). If the last member leaves, the empty group is shown to
   nobody, cannot be deleted, and its invite link still works. No rules change. Then deploy the app
   side of the group limits with it.
2. **Slowdown since the loading screen.**
3. **Leftover sweep.**
4. **Hint/guess race.**
5. **First 68 pairs.**
6. **Housekeeping.**
7. **Cutover readiness.**
