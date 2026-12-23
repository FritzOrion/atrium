# 0022: Legible and smooth glass (spike C3)

- **Status:** Accepted. A follow-up on 2026-12-22 found and fixed what slowed scrolling (see [the follow-up](#follow-up-what-slowed-scrolling)).
- **Date:** 2026-12-21
- **Deciders:** owner, Claude

## Context
HQ's look is dark "glass and depth" ([ADR 0012](0012-themeable-design-system.md)). Liquid Glass covers the chrome, translucent "smoked" cards hold the content, and a time-of-day canvas sits behind both. Spike C3 asks whether that stays legible and smooth at 120 frames a second ([PLAN.md §12](../PLAN.md#12-spikes)). It's done when text meets WCAG AA and nothing hitches. The fallback, glass on the chrome only, is already the plan.

Neither half can be settled on paper:
- **Glass shows whatever is under it,** so text on glass has no fixed background. The token tests compute contrast against known fills, and they can't see glass.
- **A hitch is a frame that reaches the screen later than expected.** Whether one happens depends on how long HQ and the system take to prepare each frame, and only a recording shows that.

## Options
1. **Measure the screens as built, and fix what fails.** Read each word's contrast from screenshots, and record hitches with Instruments.
   - For: it tests what the owner sees, including glass at both ends of the Liquid Glass slider.
   - Against: it needs new tools. Screenshots cover the iPhone and iPad simulators only ([ADR 0016](0016-change-to-screenshot-loop.md)), and Instruments can record hitches only on the Mac until HQ runs on a device.
2. **Fall back now:** opaque cards, and glass nowhere but the chrome.
   - For: nothing to measure.
   - Against: it gives up the approved look without knowing that it fails.

## Decision
Option 1. HQ keeps glass on the chrome and smoked cards on the content, with four changes:
- **Secondary text on glass uses the on-fill shade** (`text.secondaryOnFill`), as it already did on fills, because glass brightens whatever is under it. The plain secondary shade measured under 4.5:1 on the iPad's time switch and in ⌘K. The tertiary shade, which also measured under 4.5:1, is gone, and its text uses the secondary shade.
- **A text field on glass sets its prompt's color.** The system's placeholder measured 2.4:1 in ⌘K.
- **No surface casts a shadow.** On HQ's dark canvas, removing the shadows changed pixels by at most 6 of 255 steps, both for translucent cards and for opaque ones under Reduce Transparency. Yet drawing them nearly doubled the time the system took to draw a scroll's slowest frames. The primary button keeps its colored glow, which [the follow-up](#follow-up-what-slowed-scrolling) made a shadow of the button's fill alone.
- **iPhone may run animations at 120 Hz.** iPhone runs an app's own animations at 60 Hz at most unless its `Info.plist` sets `CADisableMinimumFrameDurationOnPhone` ([Apple](https://developer.apple.com/documentation/quartzcore/optimizing-iphone-and-ipad-apps-to-support-promotion-displays)). HQ sets it. iPad and the Mac ignore it.

Two tools keep both halves measured. `make contrast` reads the contrast of every word in `make shots`' images. `make hitches` records HQ's smoothness tour on the Mac and reports its hitches step by step.

## Result

### Legibility (iPhone and iPad simulators)
`make shots` took 50 screenshots on the iPhone 18 Pro and iPad Pro 13-inch (M5) simulators, on iOS 27.3:
- each time of day, ⌘K and the Design Gallery
- the encryption screens
- Reduce Transparency, Increase Contrast and a large text size
- both ends of the Liquid Glass slider, Clear and Tinted, with and without ⌘K

`make contrast` found 6,688 words with Vision. For each word, it compares the glyphs' cores with a thin ring of background just outside the word's box. Before the changes, the same check found four real failures:

| Text | Before | After |
|---|---|---|
| The iPad's time switch | 3.97–4.68 | 5.09–14.93 |
| The ⌘K prompt | 2.37–2.67 | 6.82–8.81 |
| ⌘K's shortcut hints | 3.47–4.08 | 6.26–9.59 |
| The gallery's event end times (the tertiary shade) | 4.37–4.41 | 6.60–15.36 (all its times) |

At the ends of the Liquid Glass slider:

| Text | Clear | Tinted |
|---|---|---|
| The iPad's time switch | 5.09–6.05 | 6.05–7.58 |
| The ⌘K prompt | 6.20–8.81 | 8.34–9.12 |
| The iPhone's tab bar labels | 7.86–10.21 | 8.84–12.38 |

- **Every word under 4.5:1 is exempt.** WCAG exempts disabled buttons. These include the hero's buttons, which work from Phase 1 (3.34–3.57), and the encryption screens' "Finish" and "Unlock" until they're ready (3.76–3.77). It also exempts text dimmed behind a sheet or ⌘K.
- **The tool also lists small marks it reads as letters.** These include icons and the middle dots in lines like "5 min · due today". A dot is too small to reach its full color in the measurement. It's drawn in the same color as the words beside it, which pass.
- **Clear glass lets content show through.** Under the iPhone's tab bar, the cards' text shows through faintly (1.8:1), and Vision reads it as words. The bar's own labels stay above 7.8:1. Clear trades legibility for transparency, and the slider is the owner's to set.
- **The Mac isn't screenshotted.** Its ⌘K prompt uses the same color through the same code.

### Smoothness (the Mac)
`make hitches` builds a Release copy for the Mac it runs on and starts HQ with `-HQTour YES`. Instruments attaches with only the Hitches and Points of Interest instruments. The tour takes about 45 seconds:
1. It waits for Instruments, then settles.
2. It shows Today and scrolls it if it overflows. In these recordings Today fit in HQ's window, so it had nothing to scroll.
3. It opens and closes ⌘K three times.
4. It previews each time of day, for 2.5 seconds each.
5. It switches through the modules. It skips the Assistant, whose tabs would load the vendors' sites.
6. It scrolls the Design Gallery 2,083 points to its end and back up in 3 seconds, with a new position every frame.

Each step is a Points of Interest interval, so the report counts the hitches in each. The gallery is the heaviest screen. It shows every component at once, including glass controls and four small copies of the canvas.

HQ's budget is under 5 ms of hitches for each second of scrolling ([PLAN.md §13](../PLAN.md#13-how-well-build-the-quality-bar)). That's the line Apple's 2020 guidance called good ([WWDC20](https://developer.apple.com/videos/play/wwdc2020/10077/)). Apple's current guide calls 10 ms or less good ([Apple](https://developer.apple.com/documentation/xcode/understanding-hitches-in-your-app)), so HQ's budget is the stricter one.

**Before the change, at 120 Hz,** where a frame lasts 8.3 ms. The tour's clock then ran at about 50 frames a second. Figures are ranges across the recordings:

| | HQ (3 recordings) | HQ under Reduce Transparency (2) | A plain SwiftUI list (2) |
|---|---|---|---|
| Hitches while scrolling | 1, 7 and 7: 2.8, 19.4 and 19.4 ms a second | 8 and 0: 22.2 and 0 ms a second | 0 and 0 |
| The app's own work per frame: median, 90th percentile | 2.1–3.3, 4.8–5.9 ms | 2.9–3.2, 4.4–4.6 ms | 1.0–1.2, 3.2–3.9 ms |
| The system's time to draw a frame: median, 90th percentile, longest | 4.0–4.2, 9.3–9.8, 10.7–10.8 ms | 3.2–3.8, 6.0–7.6, 8.1–8.2 ms | 1.5–1.6, 2.2–2.4, 2.9–3.1 ms |

- **HQ's own work fit.** Its commits took under 6 ms in 9 frames of 10.
- **The system's drawing didn't.** In more than 1 frame of 10, it took longer than a 120 Hz frame lasts. In two of HQ's three recordings, HQ's own work never did, so their hitches came from the system's drawing (inferred).
- **Reduce Transparency** makes the cards opaque and the canvas a solid color, but the cards kept their shadows. The system's longest frame came within 0.2 ms of a 120 Hz frame, and one of the two recordings went over budget.
- **The control** is a plain SwiftUI list in a window the same size, scrolled the same distance the same way. It shows what the system costs with none of HQ's design.

**Finding the cost.** Later recordings of the same tour compared three builds, two recordings each. Each figure is the system's time to draw a scroll frame (90th percentile, longest):

| Build | Drawing time |
|---|---|
| As it was | 8.7–9.2, 10.5 ms |
| The canvas flattened into one bitmap (`drawingGroup`) | 8.7, 10.6–10.8 ms (no better, so not kept) |
| No surface shadows | 4.7–4.8, 5.6–6.5 ms |

Without shadows, the system's drawing of a scroll frame took at most 6.5 ms, inside a 120 Hz frame. The private notes give each recording's setup.

**What the shadows looked like** (measured):
- With translucent cards, removing them changed Today's pixels on the iPhone simulator by at most 5 of 255 steps.
- Under Reduce Transparency, removing them changed the snapshot tests' pixels by at most 6 steps, the most under the hero. In the iPhone and iPad screenshots, they had darkened the canvas by at most 5.

**The final build, at 120 Hz,** with the tour's clock now at 120 frames a second. Two recordings each:

| | HQ | HQ under Reduce Transparency | The plain list |
|---|---|---|---|
| Hitches while scrolling | 6 and 3: 16.6 and 8.3 ms a second | 3 and 1: 8.3 and 2.8 ms a second | 0 and 0 |
| The app's own work per frame: median, 90th percentile | 3.9, 4.3–4.5 ms | 3.6, 3.9–4.0 ms | 1.4, 3.6–4.0 ms |
| The system's time to draw a frame: median, 90th percentile | 3.6, 5.5–5.6 ms | 3.1–3.2, 5.0–5.2 ms | 1.7–1.9, 2.5–2.6 ms |
| The GPU's time per frame: median, 90th percentile | 3.7, 4.4 ms (one recording) | 3.2, 3.9 ms | 1.6, 1.7 ms |
| Frames taking longer than 8.3 ms from the start of the system's drawing to the GPU's end | 1 in 4 (one recording) | 1 in 7 or 8 | 1 of 355, and none |

- **Each part fits a frame on its own.** HQ's own work took at most 5.4 ms, and the system's drawing at most 7.1 ms, where a frame lasts 8.3 ms.
- **Together they fill it.** The system and the GPU took about twice as long over each of HQ's frames as over the list's. Most of HQ's frames that ran over still reached the screen on time, but 1–6 a scroll arrived a refresh late. Every late frame was exactly one refresh late, and Instruments blamed neither HQ's work nor the system's drawing.
- **So scrolling the gallery misses HQ's budget at 120 Hz.** Only one recording, under Reduce Transparency, came in under 5 ms. Three of the four meet Apple's current bar of 10 ms or less. Removing the shadows still mattered: before, at half the frame rate, the system's drawing alone ran past a frame in more than 1 frame of 10.
- **Translucency is a small part of the cost (inferred).** Reduce Transparency makes the cards, the canvas and the glass opaque. It took about 0.5 ms off the system's drawing and the GPU's work each, and halved the late frames, but HQ's frames still cost twice the list's.

[The follow-up](#follow-up-what-slowed-scrolling) found what in HQ's window cost the system twice what the list cost: the primary button's glow. The gallery is the heaviest screen by design, so Phase 1's real screens are measured as they're built.

**Not measured yet: iPhone and iPad.** Instruments needs a device, which needs the Apple Developer Program. The simulator draws with the Mac's graphics, so it can't stand in.

**Still hitching at 120 Hz.** None of these is about glass, and they're follow-ups:
- **Opening ⌘K:** 3–14 hitches in three opens. HQ's own work took about 9 ms a frame (median) while the panel opened and closed, more than a 120 Hz frame lasts. It took up to 34 ms as the panel first opened.
- **Changing the time of day:** 7–19 hitches over the 13 seconds of previews. HQ's own work took 7.3–7.9 ms a frame (median), and 11.7–13.9 ms at the 90th percentile. Time Profiler put most of it in SwiftUI redrawing the canvas and the hero's glow on the main thread. The canvas eases into each palette over two seconds, so a late frame shows as a slightly larger step of color.
- **Switching modules:** HQ took 38–40 ms (median), and up to 71 ms, to draw a module as it appeared. Instruments counted at most one hitch in the step, but each switch waits several frames.

### Follow-up: what slowed scrolling
On 2026-12-22, a follow-up found why the system took twice as long over HQ's frames as over the plain list's, and fixed it.

**A test build found the cause.** It scrolled the gallery once for each suspect, with only that suspect turned off, over five rounds in one recording. The suspects were the glass on content, a shared glass container, the cards' hairlines, the toolbar, the sidebar, the small copies of the canvas in the color swatches, the canvas itself, the scroll position and the primary button's glow. Each figure is the time from the start of the system's drawing to the GPU's end, at the 90th percentile, and the frames in each scroll where that took longer than 8.3 ms:

| Turned off | 90th percentile | Frames over 8.3 ms, per scroll |
|---|---|---|
| Nothing (4 scrolls) | 7.95–8.20 ms | 15–26 |
| The glow (4) | 5.03–5.12 ms | 0 |
| Any one other suspect (4–5 each) | 7.43–8.43 ms | 0–37 |
| Every suspect (5) | 4.22–4.63 ms | 0–1 |
| Nothing, with the glow as a shadow of the button's fill (5) | 4.93–5.20 ms | 0 |
| Nothing, with the glow as a blurred copy of the button (5) | 5.09–5.65 ms | 0 |

The test build hid the sidebar after its first round, so the table counts the later rounds only. It compares the variants with each other, not with the app. Its hitches came from HQ's own work, in every variant alike, so the table leaves them out.

**Why the glow cost so much.** SwiftUI's `.shadow` modifier gives each layer inside a view a shadow of its own. A census of the gallery's layers found three on each primary button: on the capsule, its highlight and its label. None had a path, the outline that lets the system draw a shadow without first rendering the layer. The gallery's 16 primary buttons had 48 of them. Today had 4 shadows in all.

**The fix.** The glow is now a drop shadow of the capsule's fill alone, `.fill(color.shadow(.drop(color:radius:y:)))`, with the same color, radius and offset as before. Each button has one shadow. The blurred copy measured the same, but the drop shadow is the smaller change and looks closest to before.
- **How it looks:** in `make shots`, the glow changed by at most 6 of 255 steps at standard text sizes, and by 14 at the largest, just under the button. The snapshot tests pass against their old images.
- **The rule:** `make lint` refuses the `.shadow` modifier. A shape style's shadow, `.shadow(.drop(...))`, passes, because it falls from that one shape.

**The result, in Release builds at 120 Hz.** Sessions differed. The same build took the GPU about 1.2 ms longer a frame in one session than in another, for no reason found. So builds were compared within one session, with their recordings alternating. In one session, five recordings of each:

| | Before | After (the blurred copy) |
|---|---|---|
| Frames over 8.3 ms from the start of the system's drawing to the GPU's end, per scroll | 11–17 | 0–2 |
| That time: median, 90th percentile | 5.6–5.8, 7.9–8.0 ms | 4.4–4.6, 5.2–5.7 ms |
| The system's time to draw a frame, 90th percentile | 4.2–4.5 ms | 2.6–2.9 ms |
| Hitches while scrolling | 0, 0, 1, 0 and 1 | 2, 1, 1, 0 and 1 |

In a slower session, three recordings of each, the drop shadow and the blurred copy measured the same: 0–2 frames over 8.3 ms per scroll, and 7.3–7.6 ms at the 90th percentile.

- **The late frames made the hitches.** In C3's recordings of the old code, all 13 scroll hitches came mid-scroll, 0.7–2.4 s in, where the tour scrolls fastest. In 16 recordings of the fix (13 of the blurred copy and 3 of the drop shadow), one hitch did.
- **A hitch as a scroll starts remains.** 7 of the fix's 8 scroll hitches came in a scroll's first 60 ms, and both of the old code's in the same session came in its first 70 ms. A scroll's first two or three frames came about 17 ms apart, as at 60 Hz, before they settled to one every 8.3 ms. In 6 of the 7 recordings with such a hitch, the system took 7.3–9.5 ms to draw one of the first two frames, against a median of 2–3.4 ms over the whole scroll. Two such hitches put a 3-second scroll at 5.6 ms a second. That happened in 2 of the 16 recordings, so the fix met the budget in the other 14. A scroll that starts a refresh late is hard to see. Why its first frames are slow is a follow-up. The plain list's first frame once took 12.5 ms too, so it may be the system waking from idle (a guess).
- **Instruments sometimes leaves out HQ's frames.** In some recordings, its table of HQ's frames left out up to 3 in 10 of them. Yet the system drew a new frame on nearly every refresh, and the tour's clock ran at 120 frames a second. The report now says how many of HQ's frames Instruments recorded, rather than how many HQ sent.

### Tools
- **`make contrast`** builds `scripts/contrast.swift` and runs it over `build/shots/`. It lists every line with a word under 4.5:1. WCAG exempts some, so the list is read, not counted.
- **`make shots`** now also sets Reduce Transparency the way Settings does, and both ends of the Liquid Glass slider. It sets them with each simulator's defaults (`EnhancedBackgroundContrastEnabled`, `UIViewGlassTintAmount`), then puts them back.
- **`make hitches`** runs `scripts/hitches.sh`, whose report is `scripts/hitches.swift`. It fails when scrolling goes over budget, when the trace holds too few of HQ's frames to count, or when HQ's window was on a display faster than 120 Hz. What the spike learned about recording:
  - **Use only the instruments needed.** The Animation Hitches template wrote 84 GB in 90 seconds. Recording every process made one trace take over 10 minutes to save.
  - **Instruments attaches to HQ.** HQ launched by `xctrace record --launch` didn't run its tour, so the script starts HQ itself.
  - **The tour waits for the recording.** Signposts switch on two or three seconds before Instruments records them, so the tour waits five seconds more.
  - **The tour's frame clock gets 120 frames a second at most.** It asks for the display's full rate, because left alone it ran at about 50. On a display faster than 120 Hz, HQ still sent a frame every 8.3 ms. That display showed some frames twice, and Instruments counted each as a hitch: 175–205 ms of hitches a second in eight recordings, nearly all one refresh long. So the tour moves its window to a display of 120 Hz or less, if there is one, and moves it back when it ends. The report won't judge the budget on a faster display.
  - **Instruments records only the frames the screen shows.** In one day, 10 of 21 recordings had almost none of HQ's frames, so they found almost no hitches. In seven, the Mac was locked behind its screen saver or asleep (measured from the system's logs). In the other three, HQ's window was probably covered (inferred). So `make hitches` won't start on a locked Mac, the tour notes when its window is hidden, and the report refuses a recording with too few of HQ's frames.
  - **A trace names the Mac and its model,** so traces stay in `build/`, which git ignores.
  - **Compare builds within one session, alternating their recordings.** On one day the old code measured 8.3–16.6 ms of hitches a second. On the next, with the GPU about 1.2 ms quicker a frame, it measured 0–2.8 ([the follow-up](#follow-up-what-slowed-scrolling)).

## Consequences
- **The design rule changes:** smoked cards are a fill and a hairline, and no surface casts a shadow. CLAUDE.md, [tokens.md](../design/tokens.md) and PLAN.md say so. The owner approved it, along with the scrolling budget.
- **No view takes the `.shadow` modifier,** which shadows every layer inside the view. `make lint` refuses it. A glow, like the primary button's, is a shadow of one shape's fill.
- **Every new screen gets measured.** It goes through `make shots` and `make contrast`. Anything that scrolls or animates on the Mac also goes through `make hitches`.
- **Before Phase 1 ships,** a scroll's first frames, opening ⌘K and changing the time of day stop hitching, and switching modules gets faster. `make hitches` shows each.
- **Once the Apple Developer Program is in place,** hitches get recorded on an iPhone and an iPad, with 120 Hz on the iPhone.
- **Revisit** if Apple changes how glass draws, or if a theme brings back shadows.
