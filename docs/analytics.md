# Analytics

The web game can count a few events with [GoatCounter](https://www.goatcounter.com). It is **off**:
no site code is set, so nothing is loaded and nothing is sent. Code: `app/lib/analytics/goatcounter.dart`.

## What is sent

One `GET https://CODE.goatcounter.com/count` per event. `LANG` is `en` or `hi-en`.

| Path | When |
|---|---|
| `visit/LANG` | once per page load, with the language selected at load |
| `first-guess/LANG` | the first counted guess of a page load, in the tutorial or today's puzzle |
| `tutorial-finished/LANG` | the player leaves a won or lost tutorial for today's puzzle (not on skip) |
| `daily-started/LANG` | the first counted guess of today's puzzle |
| `daily-finished/LANG/win/N`, `.../loss/N` | today's puzzle ends; `N` is guesses plus hints |
| `share/LANG` | every tap on "Copy & Share" (the "Image" button is not counted) |
| `nudge/LANG` | every time Hinglish asks for the Hindi word |
| `not-in-list/LANG` | every "Not in word list" |

Archive, practice and pack play send no first guess, start or finish. A player who gives up today's
puzzle without a guess has a finish but no start.

The query holds only `p` (path), `t` (event name), `rnd` (cache buster) and, except on the visit,
`e=true` (an event) and `ns=1` (no sessions, so every one is counted). The visit is an ordinary
pageview, which GoatCounter counts once per visitor per 8 hours.

## What is never sent

No cookies, no identifiers, no typed words, no ranks, no puzzle date, no group code, no page address
and no referrer. GoatCounter's script is not loaded.

GoatCounter's server still sees the IP address and browser header (User-Agent) with each request, as
any server does. Its documentation says they are not stored:
<https://www.goatcounter.com/help/sessions>.

## Switching it on

1. Merge the privacy page change first. `docs/privacy-policy.md` and `privacy.html` in
   `mindmeld-payloads` say that no analytics run; they must instead say what is listed above, and
   that GoatCounter receives the IP address and browser type.
2. Then change one line in `app/lib/core/config.dart`, replacing `CODE` with the site code
   (lower-case letters, digits and hyphens):

   ```dart
   String.fromEnvironment('GOATCOUNTER_CODE', defaultValue: 'CODE');
   ```

After that every web build counts, including local ones and those CI makes; build with
`--dart-define=GOATCOUNTER_CODE=` to keep one quiet. Automated visits to the live site
(`daily-play-check`, `web-speed`) would be counted unless they block `goatcounter.com`.

## Testing

`flutter test test/goatcounter_test.dart` covers the mapping and the off switch.
`firebase-tests/analytics_check.js` plays a session in Chrome against a local stand-in, once with
analytics on and once off; the commands are at the top of the file.
