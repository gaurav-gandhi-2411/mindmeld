# Moving Warmer to Cloudflare Pages

Written 2026-12-31. Nothing has been created at Cloudflare. The workflow named below
arrives in its own pull request; merge that first. Button names come from Cloudflare's,
GitHub's, Google's and Vercel's documentation and were not clicked through. A name marked (?) may
be different on the screen.

## 1. What runs today, and what changes

| | Today | After the move |
|---|---|---|
| Game | `playwarmer.vercel.app`, deployed by you with `deploy-warmer.ps1` | `playwarmer.pages.dev`, deployed by GitHub on every merge to main |
| Daily puzzles | GitHub Pages (`mindmeld-payloads`) | Cloudflare Pages too; GitHub Pages stays |
| Old game address | is the game | redirects to the new one |

`.github/workflows/cloudflare-pages.yml` already builds the game. Until you add two secrets, its
deploy job only says that it skipped. After that, pull requests get a preview address, and a merge
to main goes to a preview, then production, with a smoke test after each (today's puzzle and one
guess in English and Hinglish). If the production test fails, the previous deployment is put back.

Cost: free. The free plan allows 20,000 files of up to 25 MiB; the game is about 65 files (55 MB,
largest 7 MB); the puzzle repository has 735 files. Its limit of 500 builds a month is for Cloudflare's own
build system. We build on GitHub and upload, so by our reading of the docs none of ours count.

## 2. Switching deployment on (players notice nothing)

The workflow must be on `main` first.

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
still works. Use the address in the `Live on` line everywhere this page says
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
4. Make the monitors check both addresses: `scripts/check_uptime.py` here and `scripts/monitor.py`
   in `mindmeld-payloads`.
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

## 4. Cutover (your go)

Do the steps in order. `NEW` is the `Live on` address.

| # | Who | Step | Undo |
|---|---|---|---|
| 1 | You | Allow the new address in Google (below) | Remove the two entries |
| 2 | You | Check Friends on `NEW` (below) | nothing to undo |
| 3 | Code | Privacy page names Cloudflare instead of Vercel: `docs/privacy-policy.md` and `privacy.html` in `mindmeld-payloads` | Revert |
| 4 | Code | Pull request that changes the address (below) | Revert and merge; `NEW` redeploys itself |
| 5 | You or CC | Redirect the old address (below) | Point the alias back (below) |
| 6 | You or CC | Smoke test (below) | |

**1. Google** (project `warmer-prod-260813`)

- `console.cloud.google.com` > **APIs & Services** > **Credentials** > **API keys** >
  **Browser key (auto created by Firebase)** (?) > **Website restrictions** > **Add** >
  `https://playwarmer.pages.dev/*` > **Save**. Keep the existing entries.
- `console.firebase.google.com` > **Authentication** > **Settings** > **Authorized domains** >
  **Add domain** > `playwarmer.pages.dev`.

Preview addresses are not added, so Friends does not work on previews.

**2. Friends.** Open `NEW`, go to Friends, create a test group, enter its code on a second device
(also on `NEW`), finish a puzzle and see it on the leaderboard. Then use **Delete my data** in Settings on both.
Links shared at this point still say vercel.app.

**4. Address change.** Replace `playwarmer.vercel.app` in:
`app/lib/core/config.dart`, `app/lib/social/social_models.dart`,
`app/lib/features/win/win_screen.dart`, `app/web/index.html` (link previews),
`scripts/send_daily_notification.py`, `scripts/check_uptime.py`,
`.github/workflows/daily-play-check.yml`, `.github/workflows/web-speed.yml`,
`firebase-tests/*.js`, `deploy-warmer.ps1`, `README.md`, `ops/runbooks/secret-rotation.md`, the tests under `app/test/` and `scripts/test_check_uptime.py`, and
`GAME` in `mindmeld-payloads/scripts/monitor.py`. Then run `git grep playwarmer.vercel.app` for
anything added since. `play/index.html` in `mindmeld-payloads` points to `playmindmeld.vercel.app`;
change it too.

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

```powershell
cd C:\Users\gaura\ml-projects\mindmeld
git switch main
git pull
cd C:\Users\gaura\ml-projects\mindmeld\ops\vercel-redirect
npx vercel ls playwarmer       # write down the current production deployment's address
npx vercel link --yes --project=playwarmer
npx vercel deploy --prod --yes # prints the new deployment's address
npx vercel alias set <new-deployment-address> playwarmer.vercel.app
```

`playmindmeld.vercel.app` already redirects to `playwarmer.vercel.app`, so it follows.
**Do not run `deploy-warmer.ps1` after this**: it would put the game back on the old address.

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
workflow by hand (**Actions** > **Cloudflare Pages** > **Run workflow**) and **Daily play check** the
same way.

**If the new site breaks later:** Cloudflare dashboard > **Workers & Pages** > `playwarmer` >
**Deployments** > the three dots on a good deployment > **Rollback to this deployment**.

## 5. What players lose or notice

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
streak and break their groups, and the day-2 and day-7 return figures.
