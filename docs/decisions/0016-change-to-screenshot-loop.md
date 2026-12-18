# 0016: The change-to-screenshot loop (spike C6)

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** Claude, within the plan the owner approved ([PLAN.md §12](../PLAN.md#12-spikes))

## Context
Claude writes most of HQ's code but can't see a screen. To check a visual change, it needs a picture of the real app, fast enough to take one after every change. Spike C6 passes when a code change reaches a verified screenshot in under 3 minutes ([PLAN.md §12](../PLAN.md#12-spikes)), which is also a Phase 0 exit criterion.

## Options
1. **Simulator screenshots from a script.** Build, install on the iPhone or iPad simulator, launch with arguments that pick the screen, time of day and accessibility settings, then capture with `simctl`.
   - Pros: no extra permissions. The images are repeatable, with a fixed status bar and made-up owner details. They show the real app, Liquid Glass included.
   - Cons: a script can't tap, so each screen worth checking needs a launch argument or a link. iPhone and iPad only.
2. **Xcode's MCP server** (`xcrun mcpbridge`), which renders SwiftUI previews.
   - Pros: quick for a single view, with no app launch.
   - Cons: it works through a running Xcode with agent access turned on, and a preview isn't the whole app.
3. **Snapshot tests** (swift-snapshot-testing) on the simulator.
   - Pros: exact and automatic across dark mode, Increase Contrast, Reduce Transparency and text sizes, so they catch regressions.
   - Cons: Liquid Glass doesn't render in them, and they show components, not the app.
4. **Mac window captures** (`screencapture`). These need the Screen Recording permission for the terminal, which would let any program run from it record the whole screen.

## Decision
Option 1 to check each change, with option 3 guarding against regressions.
- **`make shot SHOT=<name> ARGS="<launch arguments>"`** builds, then captures one screen on the iPhone simulator. `HQ_SHOT_DEVICE` and `HQ_SHOT_PHASE` pick another simulator or time of day.
- **`make shots`** captures the full review set on iPhone and iPad: each time of day, ⌘K, the gallery, Reduce Transparency, Increase Contrast and a large text size.
- **`make snapshots`** runs the snapshot tests, and `make check` includes them.
- **Launch arguments** (CLAUDE.md) choose what a screenshot shows: `-HQModule`, `-HQLink`, `-HQOpenPalette`, `-HQDayPhase` and the accessibility settings. They never touch data.

## Result
The spike passed with a wide margin. Timed on the development Mac:

| Step | Time |
|---|---|
| An edit, then an incremental iOS build | 4–7 s |
| Install, launch and capture | about 4 s |
| `make shot`, from an edit to the image | 13 s |
| `make shot` with no edit, for another screen | 12 s |
| `scripts/shots.sh`, the full set of 24 images on two simulators | 112 s, plus the build |

A deliberately visible text change appeared in the captured image, so the loop shows the new code, not an old build.

## Consequences
- **Every screen needs a way in at launch:** its module ID, or an `hq://` link for a section.
- **Images are reviewed before any is committed,** for made-up data only (CLAUDE.md).
- **The Mac app isn't captured.**
  - Claude hasn't asked for Screen Recording, because it's too broad a permission for screenshots.
  - Mac UI tests could capture windows, but they need macOS Automation Mode. It's off, and turning it on asks for the owner's password.
  - Until one of those changes, the owner checks the Mac app by hand.
- **Xcode's MCP server stays optional,** for previews. The loop doesn't depend on it.
- **Revisit** if builds slow down enough to threaten the 3-minute budget, or if the owner turns on Automation Mode. Then Mac screenshots can come from UI tests.
