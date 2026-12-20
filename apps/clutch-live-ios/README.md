# Clutch Live (iOS)

A native SwiftUI app and WidgetKit widget, ported from the **Clutch Live** Claude iPhone widget. It shows the closest live game late in the game across the NBA, NHL, NFL, college football and men's college basketball, ranked by a 0–100 **clutch rating**:

```
clutch = close × late (+0.1 in overtime), capped at 100
close  = max(0, 1 − |margin| / scale)      scale: NBA/CBB 15 · NFL/CFB 17 · NHL 3
late   = 0.2 + 0.8 × (elapsed / regulation)²
```

## What's here

| Path | What it is |
|---|---|
| `project.yml` | XcodeGen spec: app target + widget extension, iOS 17+, iPhone |
| `Shared/Models.swift` | `League`, `Game`, and the clutch-rating formula |
| `Shared/ScoreService.swift` | Fetches and ranks ESPN scoreboards. One league failing doesn't stop the rest |
| `Shared/BoardViews.swift` | Arena-scoreboard palette and views that both targets use (board, meter, rows) |
| `App/ClutchLiveApp.swift` | The app: hero board, live-by-league counts, game list, pull-to-refresh, 60 s polling while open |
| `Widget/ClutchWidget.swift` | Home Screen widget (small/medium/large), Lock Screen widget (circular/rectangular/inline), a refresh button, Smart Stack relevance |
| `App/Assets.xcassets` | App icon (1024 px), accent amber `#FFB020`, launch background `#12151C` |
| `*/PrivacyInfo.xcprivacy` | Privacy manifests: no tracking, no data collected |

## Build it (on a Mac)

```bash
brew install xcodegen
cd apps/clutch-live-ios
xcodegen               # writes ClutchLive.xcodeproj
open ClutchLive.xcodeproj
```

1. In both targets, under **Signing & Capabilities**, pick your team. You can also set `DEVELOPMENT_TEAM` in `project.yml`.
2. Change the bundle IDs from `com.example.clutchlive` / `com.example.clutchlive.widget` to your own. The widget's ID must start with the app's.
3. Run on a device or simulator, then long-press the Home Screen → **+** → Clutch Live to add the widget.

## Before App Store submission

- [ ] **Data source.** `site.api.espn.com` is an undocumented public endpoint with no license for commercial use. Apple can reject an app that depends on third-party content without permission (guideline 5.2). Before you ship, move `ScoreService` to a licensed feed such as SportsDataIO, Sportradar or API-Sports. Only `ScoreService.swift` needs to change.
- [ ] Apple Developer Program membership. Create the App ID and the App Store Connect record.
- [ ] Final bundle IDs, version and build number (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`).
- [ ] Screenshots: 6.9" and 6.5" iPhone, including the widget on the Home Screen.
- [ ] A privacy policy URL. "Data Not Collected" matches the current code.
- [ ] Choose an age rating. Category is set to Sports.
- [ ] Check that the "Clutch" name is free to use in your markets.
- [ ] Product → Archive → Distribute → App Store Connect → TestFlight.

## Notes

- The widget asks for a new timeline every 15 minutes. iOS decides the actual timing, and a very clutch game raises the widget's Smart Stack relevance.
- Tapping a game opens its ESPN game page.
- Ideas for later: Live Activities for the top game, push alerts when a game goes over 80, and favorite teams.
