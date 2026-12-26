# 0002: A native SwiftUI app for Apple platforms

- **Status:** Accepted ("for now"). Amended by [0024](0024-sync-through-cloudflare-d1.md): personal data no longer syncs through CloudKit, so a client on another platform is possible later.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
HQ runs on Mac, iPhone and iPad, with Apple Watch later. It has one user. The features that make it worth building are mostly platform features:
- Liquid Glass
- widgets and Live Activities
- App Intents (Siri, Shortcuts, Spotlight)
- HealthKit
- Apple's free on-device Foundation Models
- a Mac menu-bar item and global hotkeys
- CloudKit

## Options
1. **SwiftUI multiplatform.** Full access to all of the above, and one codebase for the three platforms. Apple-only.
2. **React Native / Expo.** One codebase that could also reach Android and the web. Weak macOS support, no real Liquid Glass, and HealthKit, widgets and Foundation Models only through native modules.
3. **Flutter.** The same trade-offs as option 2, and a non-native look on Apple platforms.
4. **A web app or PWA, or Electron/Tauri on the Mac.** Reaches any device, but loses most of the platform features and has weak offline support.

## Decision
SwiftUI multiplatform, targeting iOS/iPadOS/macOS 27, with watchOS 27 later.
- Swift 6 language mode, set explicitly.
- One local Swift package, `HQKit`, with thin app targets.
- The details are in `PLAN.md` §7.3.

## Consequences
- HQ gets the best Apple integration and performance, and the most work is shared across Mac, iPhone and iPad.
- No Windows, Android or web client. The owner accepted this "for now".
- **Keeping the door open:**
  - The companion server's API is an OpenAPI contract, so a future web client could use it.
  - Personal data syncs through CloudKit ([0003](0003-hybrid-sync.md)), which non-Apple clients can't read. A second client would need the sync layer swapped too, and `Sync` is its own module for that reason.
- **Revisit if** the owner needs HQ on a non-Apple device, such as a work PC or a browser.
