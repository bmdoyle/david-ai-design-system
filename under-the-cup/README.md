# Under the Cup

An original bluffing dice game in the Liar's Dice / Perudo family, built to beat the current App Store entry for friends-and-family play.

Single file, no build step, no dependencies: `index.html` plus a PWA manifest, icon and offline service worker.

## The app we're up against

**Liar's Dice: Play with Friends** by Cody Ni ([App Store, id6767948698](https://apps.apple.com/us/app/liars-dice-play-with-friends/id6767948698)), as of Dec 2026:

| | Theirs | Under the Cup |
|---|---|---|
| Runs on | iOS / iPadOS / macOS **26+ only** | Any phone, tablet or laptop browser; installable as a PWA |
| Joining friends | Everyone installs the app, then enters a 4-letter code | 4-letter code in the browser, nothing to install |
| Max players | 6 | 8 (solo: you + up to 7 rivals; pass & play mixes people and bots) |
| Cosmetics | 10+ paid themes and emotes, $2.99–$24.99 ("All Themes" $24.99) | All 4 tables free, nothing to buy |
| Rules | Classic only (1s wild) | Wild ones, Palifico, Spot on and 3–6 starting dice, each on or off |
| Learning curve | None built in | **Odds coach**: shows the real chance a bid is true, from your own dice |
| Online fairness | Trust the server | **Commit-reveal dice**: each phone seals a secret before the round seed exists, so no one (not even the host) can choose or see another player's dice. Every seal is checked at the reveal |
| Accessibility | — | Large-dice mode, 44px+ targets, screen-reader labels, reduced motion, keyboard play |
| Traction | 10 ratings (all 5★), 3 written reviews | — |

Note: their listing says "no ads, no tracking", but the store shows **in-app purchases**, so "no IAP" isn't accurate for them. That's an opening: "Everything free, forever" is a real difference.

## What's in the build

- **Solo**: 1–7 computer rivals with distinct tempers (bold/cautious tilt) and three skill levels. Sharp rivals read other players' bids.
- **Pass & play**: 2–8 people on one device, optionally with bots. A handoff screen between turns and hold-to-peek dice.
- **Online room**: host creates a 4-letter code; others join from the same page. The host's page is the authority, sends absolute state on a heartbeat and recovers from dropped messages. The host can remove a stuck player.
- Press-and-hold bid stepper, minimum legal raise pre-filled, illegal bids explained rather than silently refused.
- Local win record, streaks and call accuracy, stored on the device only.

## Tested

Automated Playwright runs (headless Chromium):
- solo game played to a winner, phone and desktop widths
- pass & play handoff and hold-to-peek
- 3-player online game over a mock room transport **with 15% of messages dropped**: 12 rounds to a winner, all three screens agreed, no errors.

## Launch notes

1. **Web/PWA, today**: host this folder on any static host (GitHub Pages, Netlify). Solo and pass & play work fully offline.
2. **Online rooms** currently use the claude.ai artifact `room` capability, which only admits people the artifact is shared with. For a public launch, swap the transport for a small realtime service (Supabase Realtime, PartyKit, Ably…). The page only uses `join`, `emit`, `on`, `presence`, `peers` and `onPeers`, so the swap is contained in `netEnter`.
3. **App Store**: wrap with Capacitor for iOS 15+ (vs their iOS 26 floor), keep the same web code, and lead the listing with "Everything free. No install needed for your friends."
