# Web Monetization — Phase 4 Plan

## Current state

The app has no ad or purchase code on any platform. It was removed on 2027-01-02: web, the
one shipped platform, never showed a real ad or sold anything. Hints are given at once, and each
one uses a guess. The old code is in git history.

## Phase 4: rewarded web ads (not built)

The integration point would be the hint flow (`_grantHint` in
`app/lib/features/puzzle/puzzle_screen.dart`): ask an ad gate before revealing the hint. The
`HintGate` interface that did this was removed with the native ad code and would have to be
written again.

A web gate would use the **Google Ad Placement API** (formerly H5 Games Ads / AFG rewarded
interstitials):

1. Load the AFG SDK script (`//pagead2.googlesyndication.com/pagead/js/adsbygoogle.js`).
2. Call `adBreak({ type: 'reward', ... })` when the player taps the hint button.
3. Reveal the hint on the reward callback.
4. Reveal the hint anyway if the ad slot returns no fill.

AFG documentation: https://developers.google.com/ad-placement/apis/adbreak
