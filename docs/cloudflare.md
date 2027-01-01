# Moving Warmer to Cloudflare Pages

Written 2026-12-31, checked against the merged workflow 2027-01-01. Nothing has been created at
Cloudflare. The workflow named below is on `main` and builds on every merge; it deploys nothing
until the two secrets exist. Button names come from Cloudflare's,
GitHub's, Google's and Vercel's documentation and were not clicked through. A name marked (?) may
be different on the screen.

**You** is the owner. **CC** is Claude Code. Every pull request is written by CC and merged by you.

## 1. What runs today, and what changes

| | Today | After the move |
|---|---|---|
| Game | `playwarmer.vercel.app`, deployed by you with `deploy-warmer.ps1` | `playwarmer.pages.dev`, deployed by GitHub on every merge to main |
| Daily puzzles | GitHub Pages (`mindmeld-payloads`) | Cloudflare Pages too; GitHub Pages stays |
| Old game address | is the game | redirects to the new one |

`.github/workflows/cloudflare-pages.yml` already builds the game. Until you add two secrets, its
deploy job only says that it skipped. After that, a pull request that changes the game or this
deployment gets a preview address, and a merge
to main goes to a preview, then production, with a smoke test after each (today's puzzle and one
guess in English and Hinglish). If the production test fails, the previous deployment is put back.

Cost: free. The free plan allows 20,000 files of up to 25 MiB; the game is 67 files (55 MB,
largest 7 MB); the puzzle repository has 735 files. Its limit of 500 builds a month is for Cloudflare's own
build system. We build on GitHub and upload, so by our reading of the docs none of ours count.

## 2. Switching deployment on (players notice nothing)

1. **Account.** Open `https://dash.cloudflare.com/sign-up`, enter your email and a password, select
   **Sign up**, and confirm the email Cloudflare sends.
2. **Project: nothing to click.** The first workflow run creates `playwarmer` as a Direct Upload
   project with production branch `main`. It refuses to deploy if that branch is anything else.
3. **API token.** Profile icon (top right) > **Settings** > **Account settings** >
   **Access management** > **Account API tokens** > **Create token**. Name it `warmer-deploy`.
   Scope: this one account only, called **Entire Account** (?). Permission: **Cloudflare Pages**,
   **Edit** (?). Nothing else. Expiry: **1 year**, and note the date. **Review token** (or
   **Continue to summary**) > **Create token**. Copy it now; it is shown once.
4. **Account ID.** On the dashboard press `Ctrl+K`, type `Copy account ID`, select it.
5. **GitHub secrets.** `github.com/gaurav-gandhi-2411/mindmeld` > **Settings** >
   **Secrets and variables** > **Actions** > **New repository secret**. Name
   `CLOUDFLARE_API_TOKEN`, paste the token, **Add secret**. Again for `CLOUDFLARE_ACCOUNT_ID`.
6. **Run it.** **Actions** > **Cloudflare Pages** > **Run workflow** > branch `main` >
   **Run workflow**.
7. **Success** is two green jobs, and a run summary with a `Preview:` line and a `Live on` line.
   Open the `Live on` address and play.

**If the name is taken**, Cloudflare adds some characters (`playwarmer-abc.pages.dev`). The workflow
still works, because it asks Cloudflare for the address. Use the address in the `Live on` line everywhere this page says
`playwarmer.pages.dev`. The address of a project cannot be changed later.

A new account may be stopped from creating projects for up to 48 hours. If the run fails for that
reason, wait and run it again.

## 3. Moving the daily puzzles (before the game's address)

Players lose nothing here. GitHub Pages keeps publishing the same files throughout.

**You:** add the same two secrets to the other repo, `github.com/gaurav-gandhi-2411/mindmeld-payloads`,
as in step 5 above. **CC:** everything below, as pull requests that you merge.

1. **Second project, `playwarmer-payloads`.** Add a workflow to `mindmeld-payloads`. It creates the
   project through Cloudflare's API if it is missing, with production branch `main`, as
   `scripts/cloudflare_pages.py` does here. On every push to main it copies `manifest.json`, `en/`, `hi-en/`, `packs/`,
   `onboarding/`, `play/` and `privacy.html` into an empty folder and runs
   `wrangler pages deploy <folder> --project-name playwarmer-payloads --branch main`. If the name is
   taken, use the address the run prints.
2. The folder also needs a `404.html` (without one, a missing day answers 200 with a web page) and
   this `_headers`, which matches what GitHub Pages sends today:

   ```
   /*
     Access-Control-Allow-Origin: *
     Cache-Control: public, max-age=600
   ```

   Checked locally: a `.json.gz` file is served as `application/gzip`, byte for byte, with no
   `Content-Encoding`, which is what the app expects.
3. Check that every file listed in `manifest.json` is identical at both addresses.
4. Make `scripts/monitor.py` in `mindmeld-payloads` check both addresses. It runs hourly and is the
   only scheduled check of the puzzle files. (`uptime-check.yml` here has been switched off since
   2026-11-02, so `scripts/check_uptime.py` only runs by hand.)
5. Point the app at the new address, in one pull request:
   - `app/lib/core/config.dart` (`payloadBaseUrl`)
   - `scripts/web_sw/flutter_service_worker.js` (`PUZZLE_ORIGIN`; without it, offline play breaks)
   - `app/lib/features/settings/settings_screen.dart` (privacy link) and
     `app/test/settings_privacy_test.dart`
   - `docs/privacy-policy.md`, and `privacy.html` in `mindmeld-payloads` (they name GitHub as the
     puzzle host)
   - `scripts/check_uptime.py`, `scripts/puzzle_check.py`, `scripts/test_puzzle_check.py`
   - `firebase-tests/analytics_check.js` (matches `/mindmeld-payloads/` in the address)
   - `app/integration_test/app_test.dart` (comment), `.github/workflows/e2e-web.yml` (comment),
     `README.md`
6. Deploy (`deploy-warmer.ps1`, as usual) and play one guess in both languages.

Rollback: revert that pull request and deploy again. **Keep GitHub Pages publishing**: installed
copies of the old app read from it, and it is the way back. There is no automatic fallback inside
the app.

## 4. Before the cutover: what must be true

Check each group at the point its heading names. `NEW` is the `Live on` address. If a line is not
true, stop there.

**Before step 1**

| # | Must be true | How to check |
|---|---|---|
| 1 | Section 2 is done and the newest run on `main` deployed | **Actions** > **Cloudflare Pages**: newest `main` run is green, and its summary has a `Live on` line |
| 2 | You know the exact `NEW` address | The `Live on` line. If it is not `playwarmer.pages.dev`, use what it says everywhere below |
| 3 | `NEW` is at least as new as the old address | Compare the date of that run with the "created" date from command C. The run must be later |
| 4 | Puzzle files come from the address you intend | Section 3 is finished and deployed, or you decided to leave the puzzles on GitHub Pages. Both work. In `NEW`, browser tools > **Network** shows which address today's puzzle came from |
| 5 | If section 3 is done, both puzzle addresses are monitored | `scripts/monitor.py` in `mindmeld-payloads` names both |
| 6 | No alert is open | No open issue labelled `play-alert` here, or `payload-alert` in `mindmeld-payloads` |
| 7 | The way back is written down | The deployment address from command C |
| 8 | The private test has not started | See "Timing" in section 6 |

**After step 1, before step 2**

| # | Must be true | How to check |
|---|---|---|
| 9 | The browser key accepts `NEW` | Command A lists `https://playwarmer.pages.dev/*` as well as the three entries there today |
| 10 | Firebase sign-in accepts `NEW` | Command B prints `OK`. If it prints an error, check step 1 again; do not run the fix it suggests |

**After step 4, before step 5**

| # | Must be true | How to check |
|---|---|---|
| 11 | `NEW` has the address change | The **Cloudflare Pages** run of that merge is green with a `Live on` line. Play one guess on `NEW` and share: the link is `NEW` |

These commands only read. Run them in a folder holding an up-to-date copy of this repository.

```powershell
# A: which addresses the browser key accepts (does not print the key)
gcloud services api-keys list --project=warmer-prod-260813 --account=gaurav.gandhi1129@gmail.com --format="yaml(displayName,restrictions.browserKeyRestrictions.allowedReferrers)"

# B: which addresses sign-in accepts
$env:CLOUDSDK_CORE_ACCOUNT = "gaurav.gandhi1129@gmail.com"
python scripts/check_authorized_domains.py --project-id warmer-prod-260813 --domain playwarmer.pages.dev

# C: which deployment the old address serves now, and when it was created
npx vercel inspect playwarmer.vercel.app
```

**Changed by the address pull request** (step 4 of the cutover). Before merging it, check that it
covers:

| What | Where |
|---|---|
| Address in the share text and on the result card | `app/lib/core/config.dart` (`playUrl`), `app/lib/features/win/win_screen.dart` |
| Group invite links | `app/lib/social/social_models.dart` (`joinLink`) |
| Canonical address, link previews and their image | `app/web/index.html`: `canonical`, `og:url`, `og:image`, `twitter:image` |
| Sitemap | `app/web/sitemap.xml`, and the `Sitemap:` line in `app/web/robots.txt` |
| Monitors | `.github/workflows/daily-play-check.yml` (daily), and `GAME` in `mindmeld-payloads/scripts/monitor.py` (hourly; its own pull request there) |

`scripts/test_loading_screen.py` fails if the canonical address, `og:url`, the sitemap and
`robots.txt` disagree.

**Analytics.** GoatCounter needs no change. Its documentation describes no list of allowed sites and
no check of who owns the site, and says it "doesn't store the domain a pageview belongs to"
(<https://www.goatcounter.com/help/domains>, read 2027-01-01). So visits to the old address, to
`NEW` and to previews are counted together. If analytics are already on, write down the cutover date.


## 5. Cutover (your go)

Do the steps in order.

| # | Who | Step | Undo |
|---|---|---|---|
| 1 | You | Allow the new address in Google (below), then run commands A and B | Remove the two entries |
| 2 | You | Check Friends on `NEW` (below) | nothing to undo |
| 3 | CC, you merge | Privacy page names Cloudflare as well as Vercel: `docs/privacy-policy.md` here, `privacy.html` in `mindmeld-payloads` (one pull request each) | Revert |
| 4 | CC, you merge | Pull request that changes the address (below), and one in `mindmeld-payloads` for the files there | Revert and merge; `NEW` redeploys itself |
| 5 | CC, after your go | Redirect the old address (below) | Point the alias back (below) |
| 6 | CC | Smoke test (below) | |

**1. Google** (project `warmer-prod-260813`)

- `console.cloud.google.com` > **APIs & Services** > **Credentials** > **API keys** >
  **Browser key (auto created by Firebase)** (?) > **Website restrictions** > **Add** >
  `https://playwarmer.pages.dev/*` > **Save**. Keep the existing entries.
- `console.firebase.google.com` > **Authentication** > **Settings** > **Authorized domains** >
  **Add domain** > `playwarmer.pages.dev`.

Preview addresses are not added, so Friends does not work on previews.

**2. Friends.** Open `NEW`, go to Friends, create a test group, enter its code on a second device
(also on `NEW`), finish a puzzle and see it on the leaderboard. Try **Leave group** on one of them. Then use **Delete my data** in Settings on both.
Links shared at this point still say vercel.app.

**4. Address change.** Replace `playwarmer.vercel.app` in:
`app/lib/core/config.dart`, `app/lib/social/social_models.dart`,
`app/lib/features/win/win_screen.dart`, `app/web/index.html` (canonical address and link previews),
`app/web/robots.txt`, `app/web/sitemap.xml`,
`scripts/send_daily_notification.py`, `scripts/check_uptime.py`,
`.github/workflows/daily-play-check.yml`, `.github/workflows/web-speed.yml`,
`firebase-tests/*.js`, `README.md`, `ops/runbooks/secret-rotation.md`,
`scripts/test_check_uptime.py`, `app/test/share_card_test.dart`, `app/test/share_screen_test.dart`,
`app/test/social_models_test.dart`, and
`GAME` in `mindmeld-payloads/scripts/monitor.py`. Then run `git grep playwarmer.vercel.app` for
anything added since. `play/index.html` in `mindmeld-payloads` points to `playmindmeld.vercel.app`;
change it too. Also
`docs/firebase-setup.md`, `ops/runbooks/clean-break-migration.md`, `docs/drafts/how-warmer-works.md`, `docs/known-limitations.md`, and the examples in
`scripts/check_authorized_domains.py`, `e2e-web.yml` and `uptime-check.yml`. Leave dated records
(`PLAN.md`, `spec-*.md`, `reports/`, `generator/evals/`) as they are.

Outside these two repositories the old address is also on the public Hugging Face model card
(`generator/evals/finetune/data/hf_model_card.md`) and in `gg-portfolio`, which has a link check. The
redirect keeps both working; change them later.

It also makes `deploy-warmer.ps1` stop with a message that production is now Cloudflare, and
`README.md` and `docs/runbook.md` describe the new way to deploy.

The same pull request adds `ops/vercel-redirect/vercel.json` (leave `app/web/vercel.json` alone):

```json
{
  "$schema": "https://openapi.vercel.sh/vercel.json",
  "redirects": [{ "source": "/(.*)", "destination": "https://playwarmer.pages.dev/$1", "permanent": true }]
}
```

Keep `/(.*)`: the `/:path*` form does not match the home page.

**5. Redirect**, in PowerShell. This is a production deploy from your machine, allowed for this project
only until the Cloudflare pipeline is live. It is the last one.

Run one line at a time. **If a line shows an error, stop.** It works from a fresh copy, and `--cwd`
names the folder each time, so that no other folder can be uploaded to production by mistake.

```powershell
npx vercel inspect playwarmer.vercel.app   # write down the deployment address: the way back
git clone --depth 1 https://github.com/gaurav-gandhi-2411/mindmeld.git "$env:TEMP\warmer-cutover"
Get-ChildItem "$env:TEMP\warmer-cutover\ops\vercel-redirect"   # must list vercel.json and nothing else
npx vercel link --yes --project=playwarmer --cwd "$env:TEMP\warmer-cutover\ops\vercel-redirect"
npx vercel deploy --prod --yes --cwd "$env:TEMP\warmer-cutover\ops\vercel-redirect"   # prints the new address
npx vercel alias set <new-deployment-address> playwarmer.vercel.app
```

`playmindmeld.vercel.app` already redirects to `playwarmer.vercel.app`, so it follows.
**Do not run an older copy of `deploy-warmer.ps1` after this**: it would put the game back on the old address.

Undo:

```powershell
npx vercel alias set <old-deployment-address> playwarmer.vercel.app
```

The redirect is sent with `max-age=0, must-revalidate` (as `playmindmeld.vercel.app`'s is today), so
browsers ask again and see the undo. Check that header in step 6.

**6. Smoke test**

```powershell
curl.exe -sI https://playwarmer.vercel.app/
curl.exe -sI "https://playwarmer.vercel.app/join/TEST?x=1"
```

Both must say `308`, with `location:` on the new address and the same path and query. Then run the
workflow by hand (**Actions** > **Cloudflare Pages** > **Run workflow**), **Daily play check** the
same way, and **Payload monitor** in `mindmeld-payloads`.

**If the new site breaks later:** Cloudflare dashboard > **Workers & Pages** > `playwarmer` >
**Deployments** > the three dots on a good deployment > **Rollback to this deployment**.

## 6. What players lose or notice

A browser keeps everything per address, and the app has no export or account. At the new address a
player starts from zero:

| Lost | Why |
|---|---|
| Streak and statistics | stored in this address's browser database |
| Today's guesses, finished days, pack progress | the same |
| Language choice; the first-visit tutorial shows again | this address's local storage |
| Friends identity: the player is a new anonymous user | Firebase keeps the sign-in per address |
| Their groups disappear from the list; after joining again with the code they appear twice, the old entry never scores again | group membership belongs to the old user |
| **Delete my data** in Settings can no longer reach the old Friends identity | the button works only for the identity in this browser, at this address. To remove old data: press it before the move, or write to the address in the privacy policy |
| Results not yet posted to a group | local storage |
| Notification opt-in (no notifications are being sent today) | the subscription belongs to the old address |

- **Returning players do see the redirect**, also with the offline copy installed: the offline
  worker asks the network first for pages. Tested locally by installing the game at one address and
  then redirecting it to another: the visit landed on the new address with a first-visit screen.
- **Offline, they still get the old game** from the old address, with their old progress. It goes on
  until they are next online.
- **An installed app (home screen icon)** still points at the old address. It will open the new one,
  probably with a browser bar (?). The player has to install again from the new address.
- Old `/join/CODE` and shared links keep working through the redirect.

**Timing:** move before the private test of 20 to 50 people starts. Then only you and whoever has
already tried the game lose anything. After the test starts, the move would reset every tester's
streak and break their groups.
